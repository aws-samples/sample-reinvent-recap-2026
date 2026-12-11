#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Run .sql files in ONE DuckDB session and print every statement with its result.

  run_sql.py --db out/demo.duckdb --var REGION=us-east-1 sql/01_install.sql sql/02_attach.sql ...

Lines that start with "-- " outside a statement are printed as narration. ${NAME} placeholders are
filled from --var. A statement ends at a line that ends in ";" (dollar-quoted $$...$$ text may contain ";").
"""
import argparse
import os
import re
import sys
import time


def split_statements(text):
    """Return a list of ("comment", text) and ("sql", text) items."""
    items, buf = [], []
    for line in text.splitlines():
        if not buf and (line.strip() == "" or line.lstrip().startswith("--")):
            if line.strip():
                items.append(("comment", line.lstrip()[2:].strip()))
            continue
        buf.append(line)
        if line.rstrip().endswith(";") and "\n".join(buf).count("$$") % 2 == 0:
            items.append(("sql", "\n".join(buf).rstrip().rstrip(";")))
            buf = []
    if buf:
        items.append(("sql", "\n".join(buf).rstrip().rstrip(";")))
    return items


SAFE_VALUE = re.compile(r"[A-Za-z0-9_.-]+")
PATH_VARS = frozenset({"DATA_DIR", "OUT_DIR"})
CREDENTIAL_SHAPES = (
    re.compile(r"CREDENTIAL_PROVIDER aws_default_chain"),
    re.compile(r"CREDENTIAL_PROVIDER profile, PROFILE '[A-Za-z0-9_.+@-]+'"),
)


def sql_value(name, value):
    """Check or escape one --var value before it is pasted into SQL (DuckDB SQL can read and write files).

    Paths go inside '...', so a quote is doubled. CREDENTIAL must be one of the two clauses run.sh builds.
    Every other value must be a plain name.
    """
    if name in PATH_VARS:
        return value.replace("'", "''")
    if name == "CREDENTIAL":
        if any(p.fullmatch(value) for p in CREDENTIAL_SHAPES):
            return value
        raise ValueError("--var CREDENTIAL is not one of the clauses run.sh builds")
    if not SAFE_VALUE.fullmatch(value):
        raise ValueError(f"--var {name}={value!r}: only letters, digits, '_', '.' and '-' are allowed")
    return value


def render(text, variables):
    def sub(m):
        name = m.group(1)
        if name not in variables:
            raise KeyError("no value for ${%s}; pass --var %s=..." % (name, name))
        return sql_value(name, variables[name])
    return re.sub(r"\$\{([A-Z_]+)\}", sub, text)


def format_table(cols, rows):
    cells = [[("NULL" if v is None else str(v)) for v in r] for r in rows]
    widths = [max([len(c)] + [len(r[i]) for r in cells]) for i, c in enumerate(cols)]
    line = "  ".join(c.ljust(w) for c, w in zip(cols, widths))
    out = [line, "  ".join("-" * w for w in widths)]
    out += ["  ".join(v.ljust(w) for v, w in zip(r, widths)) for r in cells]
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--db", default=":memory:")
    ap.add_argument("--var", action="append", default=[])
    ap.add_argument("files", nargs="+")
    a = ap.parse_args()
    variables = dict(v.split("=", 1) for v in a.var)

    import duckdb  # imported late so the unit tests need no DuckDB

    if not os.environ.get("SSL_CERT_FILE") and os.path.exists("/etc/ssl/cert.pem"):
        os.environ["SSL_CERT_FILE"] = "/etc/ssl/cert.pem"  # the extension reads this bundle on macOS
    con = duckdb.connect(a.db)
    print("DuckDB %s" % duckdb.__version__)
    for path in a.files:
        with open(path) as f:
            source = f.read()
        for kind, text in split_statements(render(source, variables)):
            if kind == "comment":
                print("\n# " + text)
                continue
            print("\nduckdb> " + text + ";")
            t0 = time.time()
            try:
                cur = con.execute(text)
                rows = cur.fetchall() if cur.description else None
            except Exception as e:  # show the error and stop: later steps depend on this one
                print("ERROR: %s" % e)
                sys.exit(1)
            if rows is not None:
                print(format_table([d[0] for d in cur.description], rows))
            print("[%d ms]" % int((time.time() - t0) * 1000))


if __name__ == "__main__":
    main()
