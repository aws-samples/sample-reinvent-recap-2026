# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""A guard rail for model-written SQL: one read-only SELECT/WITH statement, or a refusal.

The agent's text reaches Athena with the operator's credentials, so the tool must not run anything
but a query. This module reads the SQL the way Athena's engine (Trino) does: it walks the text once,
skips string literals and quoted identifiers, and refuses what it cannot prove is one plain query.

It is a guard rail, not a sandbox. The real control is a read-only role (README, "Run the agents
with a read-only role") plus the workgroup scan cutoff (`infra.BYTES_SCANNED_CUTOFF`).
"""

from __future__ import annotations

import re
from typing import Final

MAX_SQL_CHARS: Final[int] = 8_000
ALLOWED_FIRST_WORDS: Final[frozenset[str]] = frozenset({"SELECT", "WITH"})
# Words that start a write or an admin statement and are not Trino function names. A query that
# needs one as a name must quote it with double quotes ("update"), which the guard skips.
DENIED_WORDS: Final[frozenset[str]] = frozenset(
    {
        "ALTER",
        "CALL",
        "CREATE",
        "DELETE",
        "DROP",
        "EXECUTE",
        "GRANT",
        "INSERT",
        "MSCK",
        "OPTIMIZE",
        "PREPARE",
        "REPAIR",
        "REVOKE",
        "UNLOAD",
        "UPDATE",
        "VACUUM",
    }
)
_WORD: Final[re.Pattern[str]] = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")


class SqlRefusedError(ValueError):
    """The SQL is not one plain SELECT/WITH query. The message is safe to show the model."""


def _skip_quoted(sql: str, start: int, quote: str) -> int:
    """Index just past the closing quote. A doubled quote inside is an escaped quote."""
    i = start + 1
    while i < len(sql):
        if sql[i] == quote:
            if sql[i + 1 : i + 2] == quote:
                i += 2
                continue
            return i + 1
        i += 1
    raise SqlRefusedError("Refused: unterminated quote.")


def require_read_only(sql: str) -> str:
    """Return the query to run (stripped, one trailing `;` removed) or raise SqlRefusedError.

    Refused: empty or oversized text, control characters, non-ASCII characters outside quotes, backslashes,
    backticks, any `--` or `/* */` comment, more than one statement, a first word other than
    SELECT or WITH, and any denied write/admin word outside quotes.
    """
    if not sql.strip():
        raise SqlRefusedError("Refused: empty query.")
    if len(sql) > MAX_SQL_CHARS:
        raise SqlRefusedError(f"Refused: query longer than {MAX_SQL_CHARS} characters.")
    if any((ord(c) < 32 and c not in "\t\n\r") or ord(c) == 127 for c in sql):
        raise SqlRefusedError("Refused: control characters are not allowed.")
    # Trino has no backslash escapes; a reader that has them would see a different string end.
    if "\\" in sql or "`" in sql:
        raise SqlRefusedError("Refused: backslashes and backticks are not allowed.")
    words: list[str] = []
    end_of_statement: int | None = None
    i = 0
    while i < len(sql):
        ch = sql[i]
        if ch in "'\"":
            if end_of_statement is not None:
                raise SqlRefusedError("Refused: one statement only.")
            i = _skip_quoted(sql, i, ch)
            continue
        if ch == ";":
            if end_of_statement is not None:
                raise SqlRefusedError("Refused: one statement only.")
            end_of_statement = i
            i += 1
            continue
        if ch.isspace() and ch.isascii():
            i += 1
            continue
        if end_of_statement is not None:
            raise SqlRefusedError("Refused: one statement only.")
        if sql.startswith(("--", "/*"), i):
            raise SqlRefusedError("Refused: comments are not allowed.")
        if not ch.isascii() or not ch.isprintable():
            raise SqlRefusedError("Refused: control or non-ASCII character outside a quoted string.")
        match = _WORD.match(sql, i)
        if match is not None:
            words.append(match.group().upper())
            i = match.end()
            continue
        i += 1
    first = _WORD.match(sql.lstrip())
    if first is None or first.group().upper() not in ALLOWED_FIRST_WORDS:
        raise SqlRefusedError("Refused: only SELECT or WITH queries are allowed.")
    for word in words:
        if word in DENIED_WORDS:
            raise SqlRefusedError(f"Refused: '{word.lower()}' is not allowed in a read-only query.")
    body = sql if end_of_statement is None else sql[:end_of_statement]
    return body.strip()
