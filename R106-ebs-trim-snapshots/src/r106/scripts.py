# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Shell scripts sent to the instance with SSM Run Command (AWS-RunShellScript)."""

from __future__ import annotations

import shlex
from collections.abc import Mapping
from collections.abc import Set as AbstractSet

# name -> volume ID, for example {"notrim": "vol-0a1b...", "trim": "vol-0c2d..."}
Mounts = Mapping[str, str]


def nvme_device(volume_id: str) -> str:
    """Nitro exposes EBS as NVMe; udev links the device by its serial, the volume ID without '-'."""
    return f"/dev/disk/by-id/nvme-Amazon_Elastic_Block_Store_{volume_id.replace('-', '')}"


def stage_script(mounts: Mounts, data_gib: int) -> list[str]:
    """Format, mount and fill each volume with data_gib of random data, then flush to EBS."""
    cmds = ["set -eu"]
    for name, vol in mounts.items():
        dev, mnt = shlex.quote(nvme_device(vol)), f"/mnt/{name}"
        cmds += [
            f"for i in $(seq 60); do [ -e {dev} ] && break; sleep 2; done",
            # -K skips the discard pass: a new empty volume is already fully trimmed.
            f"mountpoint -q {mnt} || {{ mkfs.xfs -q -f -K {dev} && mkdir -p {mnt} && "
            f"mount {dev} {mnt}; }}",
        ]
    # The AMI parameter tracks the latest default kernel, and fstrim behaviour is kernel-sensitive.
    cmds.append('echo "kernel: $(uname -r)"')
    cmds.append("echo '--- what the guest OS sees (DISC-MAX 0B = no TRIM) ---'")
    cmds.append("lsblk --discard -o NAME,SERIAL,DISC-GRAN,DISC-MAX,MOUNTPOINTS")
    for name in mounts:
        cmds += [
            f"echo 'writing {data_gib} GiB of random data to /mnt/{name}'",
            f"dd if=/dev/urandom of=/mnt/{name}/data.bin bs=4M count={data_gib * 256} "
            "conv=fsync status=none",
        ]
    cmds += ["sync", "df -h " + " ".join(f"/mnt/{n}" for n in mounts)]
    return cmds


def finish_script(mounts: Mounts, trim_mounts: AbstractSet[str]) -> list[str]:
    """Delete the files, then ask each file system to TRIM its free space.

    Any failure stops the script, except fstrim on a mount not in trim_mounts: that one is
    expected to fail ("discard operation is not supported") and is the point of the demo.
    """
    cmds = ["set -eu"]
    cmds += [f"rm -f /mnt/{n}/data.bin" for n in mounts]
    cmds.append("sync")
    # Observed on XFS: fstrim right after the delete reported success but left the blocks in
    # the next snapshot. A remount commits the freed extents first, so fstrim really sends them.
    for n, vol in mounts.items():
        cmds += [f"umount /mnt/{n}", f"mount {shlex.quote(nvme_device(vol))} /mnt/{n}"]
    for n in mounts:
        cmds.append(f"echo '$ fstrim -v /mnt/{n}'")
        if n in trim_mounts:
            cmds.append(f"fstrim -v /mnt/{n} 2>&1")
        else:
            cmds.append(f"fstrim -v /mnt/{n} 2>&1 || true")
    cmds += ["sync", "df -h " + " ".join(f"/mnt/{n}" for n in mounts)]
    return cmds
