# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Download one Strands Box release asset, check it against the release's SHA256SUMS.txt, unpack it.

    python3 fetch_release.py <tag> <asset> <dest-dir>
    python3 fetch_release.py v0.4.0 box-v0.4.0-linux-arm64.tar.gz ~/.cache/.../box-linux

Standard library only. Nothing is unpacked unless the checksum matches the value pinned in this file
(PINNED) and the release's own SHA256SUMS.txt. To use another release, read its SHA256SUMS.txt, review
the release, and add the asset's SHA-256 to PINNED.
"""

import hashlib
import os
import sys
import tarfile
import urllib.request

REPO = "strands-agents/box"

# SHA-256 values pinned in this repo, read from the v0.4.0 release on 2026-12-09. A replaced release
# asset together with a replaced SHA256SUMS.txt is caught here, because both must match these values.
PINNED = {
    "box-v0.4.0-linux-arm64.tar.gz": "24638fcd01a071d4c9d68593a0217c3f4479937245ebbca185f710ed343cd390",  # pragma: allowlist secret
}


def expected_sha(sums: str, asset: str) -> str:
    """Return the checksum that SHA256SUMS.txt lists for asset, or raise."""
    for line in sums.splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[1].lstrip("*") == asset:
            return parts[0].lower()
    raise ValueError(f"{asset} is not listed in SHA256SUMS.txt")


def pinned_sha(asset: str) -> str:
    """Return the SHA-256 pinned in this repo for asset, or raise when there is none."""
    try:
        return PINNED[asset]
    except KeyError:
        raise ValueError(f"{asset} has no SHA-256 pinned in fetch_release.py (PINNED); review the release and add one") from None


def link_or_device_members(members) -> list:
    """Names of archive members that are links or devices; the demo's archive has none."""
    return [m.name for m in members if m.issym() or m.islnk() or m.isdev()]


def unpack(path: str, dest: str) -> str:
    """Unpack the archive into dest. Return a problem description, or "" when it was unpacked.

    Refuses absolute names and ../ names. Link and device members are refused by the "data" filter
    where this Python has it, and by an explicit check where it does not.
    """
    with tarfile.open(path) as t:
        members = t.getmembers()
        for m in members:
            if m.name.startswith("/") or ".." in m.name.split("/"):
                return f"unsafe path in archive: {m.name}"
        if hasattr(tarfile, "data_filter"):
            try:
                t.extractall(dest, filter="data")  # refuses links, devices and paths outside dest
            except tarfile.FilterError as e:
                return f"archive member refused: {e}"
        else:
            print(
                "warning: this Python has no tarfile data filter, so file modes are not "
                "stripped; use Python 3.12 or later",
                file=sys.stderr,
            )
            bad = link_or_device_members(members)
            if bad:
                return f"link or device member in archive: {bad[0]}; refusing on this Python"
            t.extractall(dest)  # nosec B202 - names and member types checked above
    return ""


def main(argv) -> int:
    if len(argv) != 3:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    tag, asset, dest = argv
    base = f"https://github.com/{REPO}/releases/download/{tag}/"
    try:
        pinned = pinned_sha(asset)
    except ValueError as e:
        print(str(e), file=sys.stderr)
        return 1
    sums = urllib.request.urlopen(base + "SHA256SUMS.txt", timeout=60).read().decode()  # nosec B310 - fixed https URL
    want = expected_sha(sums, asset)
    if want != pinned:
        print(f"SHA256SUMS.txt lists {want} for {asset}, but this repo pins {pinned}; not downloading", file=sys.stderr)
        return 1
    data = urllib.request.urlopen(base + asset, timeout=300).read()  # nosec B310 - fixed https URL
    got = hashlib.sha256(data).hexdigest()
    if got != pinned:
        print(f"checksum mismatch for {asset}: {got} != {pinned}", file=sys.stderr)
        return 1
    os.makedirs(dest, exist_ok=True)
    path = os.path.join(dest, asset)
    with open(path, "wb") as f:
        f.write(data)
    problem = unpack(path, dest)
    if problem:
        print(problem, file=sys.stderr)
        return 1
    print(f"checksum verified; unpacked {asset} into {dest}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
