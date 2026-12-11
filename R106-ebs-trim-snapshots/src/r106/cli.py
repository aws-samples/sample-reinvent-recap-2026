# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Entry point: python -m r106.cli {stage,finish,verify,teardown,sweep} [config flags]."""

from __future__ import annotations

import argparse
import sys
from collections.abc import Sequence

from botocore.exceptions import BotoCoreError, ClientError

from r106 import aws
from r106.blocks import decide, render_table
from r106.config import Config, ConfigError, Trim
from r106.scripts import finish_script, stage_script

EXISTING_VOLUME_STEPS = """\
Turn TRIM on for a volume that is already attached (printed, not run):
  1. ec2.modify_volume(VolumeId="vol-...", TrimOnAttach="enabled")
     CLI: aws ec2 modify-volume --volume-id vol-... --trim-on-attach enabled
  2. On the instance: sudo umount /mnt/data   (stop the app using it first)
  3. ec2.detach_volume(VolumeId="vol-...")   then wait for "available"
  4. ec2.attach_volume(VolumeId="vol-...", InstanceId="i-...", Device="/dev/sdf")
  5. ec2.describe_volumes(...)  ->  Attachments[0].TrimState == "enabled"
  6. Mount it again; fstrim.timer (on by default on Amazon Linux 2023) trims weekly.
TrimOnAttach changes on modify; TrimState changes only at the next attach."""


def _config(ns: argparse.Namespace) -> Config:
    return Config(
        region=ns.region,
        availability_zone=ns.az,
        volume_size_gib=ns.volume_size,
        data_gib=ns.data_gib,
        instance_type=ns.instance_type,
        name_prefix=ns.prefix,
        snapshot_wait_minutes=ns.snapshot_wait,
    )


def _mounts(cfg: Config, ids: dict[Trim, str]) -> dict[str, str]:
    return {cfg.volume_name(t).removeprefix(f"{cfg.name_prefix}-"): v for t, v in ids.items()}


def _indent(text: str) -> str:
    return "\n".join(f"   | {line}" for line in text.rstrip().splitlines())


def stage(c: aws.Clients, cfg: Config) -> None:
    aws.say(f"==> 1. Config: {cfg}")
    aws.say("==> Instance: role, security group, SSM endpoints, t4g instance (no public IP)")
    iid = aws.ensure_infra(c, cfg)
    aws.say("==> 2. CreateVolume x2 (gp3), TrimOnAttach disabled and enabled")
    ids = aws.create_volumes(c, cfg)
    aws.print_volumes(aws.find_volumes(c, cfg), cfg)
    aws.say(f"==> 3. AttachVolume both to {iid}, then DescribeVolumes for TrimState")
    aws.attach_volumes(c, iid, ids)
    aws.print_volumes(aws.find_volumes(c, cfg), cfg)
    aws.say(f"==> 3. Format, mount and write {cfg.data_gib} GiB of random data to each (SSM)")
    aws.say(_indent(aws.run_on_instance(c, iid, stage_script(_mounts(cfg, ids), cfg.data_gib))))
    aws.say("==> 3. Snapshot 1 of each volume")
    aws.snapshot_volumes(c, cfg, ids, 1)


def finish(c: aws.Clients, cfg: Config) -> bool:
    iid = aws.find_instance(c, cfg)
    vols = aws.find_volumes(c, cfg)
    if iid is None or len(vols) != 2:
        raise aws.DemoError("instance or volumes missing; run ./run.sh --stage first")
    ids = {t: v["VolumeId"] for t, v in vols.items()}
    aws.say("==> 4. Delete the files, run fstrim on both mounts (SSM)")
    trim_mounts = frozenset(_mounts(cfg, {Trim.ENABLED: ids[Trim.ENABLED]}))
    aws.say(_indent(aws.run_on_instance(c, iid, finish_script(_mounts(cfg, ids), trim_mounts))))
    aws.say("==> 4. Snapshot 2 of each volume")
    aws.snapshot_volumes(c, cfg, ids, 2)
    ok = verify(c, cfg)
    aws.say("==> 6. Existing volumes")
    aws.say(_indent(EXISTING_VOLUME_STEPS))
    return ok


def verify(c: aws.Clients, cfg: Config) -> bool:
    aws.say("==> 5. EBS direct APIs: ListSnapshotBlocks on every snapshot (512 KiB blocks)")
    rows = aws.table_rows(c, cfg)
    aws.say(_indent(render_table(rows)))
    verdict = decide(rows, cfg.data_gib)
    for reason in verdict.reasons:
        aws.say(f"{'PASS' if verdict.passed else 'FAIL'} {reason}")
    return verdict.passed


def main(argv: Sequence[str] | None = None) -> int:
    d = Config()
    p = argparse.ArgumentParser(prog="r106")
    p.add_argument("command", choices=["stage", "finish", "verify", "teardown", "sweep"])
    p.add_argument("--region", default=d.region)
    p.add_argument("--az", default=d.availability_zone)
    p.add_argument("--volume-size", type=int, default=d.volume_size_gib)
    p.add_argument("--data-gib", type=int, default=d.data_gib)
    p.add_argument("--instance-type", default=d.instance_type)
    p.add_argument("--prefix", default=d.name_prefix)
    p.add_argument("--snapshot-wait", type=int, default=d.snapshot_wait_minutes)
    ns = p.parse_args(argv)
    try:
        cfg = _config(ns)
        c = aws.clients(cfg)
        match ns.command:
            case "stage":
                stage(c, cfg)
                return 0
            case "finish":
                return 0 if finish(c, cfg) else 1
            case "verify":
                return 0 if verify(c, cfg) else 1
            case "teardown":
                aws.teardown(c, cfg)
                aws.say("==> Sweep: anything left with tag demo=R106 or the prefix?")
                return 1 if aws.sweep(c, cfg) else 0
            case "sweep":
                return 1 if aws.sweep(c, cfg) else 0
            case _:
                return 2
    except (ConfigError, aws.DemoError) as e:
        aws.eprint(f"ERROR {e}")
        return 1
    except (ClientError, BotoCoreError) as e:
        aws.eprint(f"ERROR AWS call failed: {e}")
        return 1


if __name__ == "__main__":
    sys.exit(main())
