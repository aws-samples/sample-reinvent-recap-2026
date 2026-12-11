# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Entry point: python -m r061.cli {plan,up,bench,verify,teardown,sweep,check} [config flags]."""

from __future__ import annotations

import argparse
import sys
from collections.abc import Sequence
from dataclasses import replace
from pathlib import Path
from typing import Final

from botocore.exceptions import BotoCoreError, ClientError

from r061 import aws
from r061.compare import Kernel, ParseError, from_json, parse, pct, render_table, to_json
from r061.config import VPC_CIDR, Config, ConfigError

RESULTS: Final[Path] = Path(__file__).resolve().parents[2] / ".demo-run" / "results.json"
# On-demand Linux, us-west-2 only (other Regions differ), from the EC2 pricing data read
# 8 December 2026 (see README).
PRICE_PER_HOUR: Final[dict[str, float]] = {"x9g.medium": 0.12212, "x8g.medium": 0.0977}
ENDPOINT_PER_HOUR: Final[float] = 0.01


def _config(ns: argparse.Namespace) -> Config:
    return Config(
        region=ns.region,
        availability_zone=ns.az,
        new_type=ns.new_type,
        old_type=ns.old_type,
        name_prefix=ns.prefix,
        stream_elements=ns.elements,
        max_lifetime_minutes=ns.max_lifetime,
    )


def plan_text(cfg: Config) -> str:
    """What `run` will create, in order. No AWS calls, so it works signed out."""
    known = [PRICE_PER_HOUR.get(t) for t in (cfg.new_type, cfg.old_type)]
    hourly = (
        f"about USD {sum(p for p in known if p) + 3 * ENDPOINT_PER_HOUR:.2f} per hour"
        if all(known)
        else "price not in the table for this size: check the EC2 pricing page"
    )
    gb = 3 * 8 * cfg.stream_elements / 1e9
    return "\n".join(
        [
            f"Plan for {cfg.region}, AZ {cfg.availability_zone} "
            "(auto = first AZ offering both types)",
            f"  0. DescribeInstanceTypeOfferings + DescribeInstanceTypes: {cfg.new_type}, "
            f"{cfg.old_type}",
            f"  1. IAM role {cfg.role_name} + instance profile {cfg.profile_name} "
            "(AmazonSSMManagedInstanceCore only)",
            f"  2. dedicated VPC {cfg.vpc_name} ({VPC_CIDR}, no internet gateway, no NAT), one "
            f"subnet and route table; your default VPC is not touched. Security groups: "
            f"{cfg.sg_name} has no inbound rule and outbound tcp 443 only (to the endpoints "
            f"and S3); {cfg.endpoint_sg_name} takes tcp 443 from {cfg.sg_name} only",
            "  3. interface VPC endpoints ssm, ssmmessages, ec2messages (private DNS, this VPC "
            "only) and an S3 gateway endpoint limited to s3:GetObject on "
            f"{cfg.repo_bucket}",
            f"  4. RunInstances x2: {cfg.new_type} and {cfg.old_type}, Amazon Linux 2023 arm64, "
            "no public IP, IMDSv2, encrypted root volume, no key pair,",
            f"     terminate on OS shutdown, shutdown timer at {cfg.max_lifetime_minutes} min",
            "  5. wait for both to be Online in SSM",
            f"  6. one SendCommand (AWS-RunShellScript) to both: gcc, bench/stream.c, "
            f"{cfg.stream_elements:,} doubles x 3 arrays ({gb:.1f} GB), 3 runs",
            "  7. table: median Copy/Scale/Add/Triad MB/s and percent difference",
            "  8. ./teardown.sh (always, unless --keep), then a sweep by tag demo=R061 and "
            f"{cfg.name_prefix}-* names",
            f"Cost (us-west-2 prices): {hourly} while running, billed per second. "
            "A full run is 20 to 30 minutes.",
        ]
    )


def up(c: aws.Clients, cfg: Config) -> list[str]:
    aws.say("==> 0. Where can both sizes run?")
    azs = aws.offered_azs(c, cfg)
    if not azs:
        raise aws.DemoError(
            f"no AZ in {cfg.region} offers both {cfg.new_type} and {cfg.old_type}; "
            "try region: us-east-1 in config.yaml"
        )
    info = aws.type_info(c, cfg)
    for t in (cfg.new_type, cfg.old_type):
        i = info[t]
        aws.say(f"   {t:<14}{i.vcpus} vCPU, {i.memory_mib // 1024} GiB, {i.arch}")
    aws.say("==> 1-3. Role, dedicated VPC, security groups, endpoints")
    aws.ensure_role(c, cfg)
    net = aws.ensure_network(c, cfg, azs)
    aws.say(f"   using {net.az} (VPC {net.vpc}, subnet {net.subnet})")
    sgs = aws.ensure_security_groups(c, cfg, net.vpc)
    aws.ensure_endpoints(c, cfg, net, sgs.endpoints)
    aws.say("==> 4. Launch both instances")
    aws.require_no_ingress(c, sgs.instance)
    ami = aws.latest_ami(c)
    root = aws.root_device(c, ami)
    aws.say(f"   AMI {ami} (latest Amazon Linux 2023 arm64), root device {root}")
    have = aws.find_instances(c, cfg)
    ids: list[str] = []
    for t in (cfg.new_type, cfg.old_type):
        if t in have:
            aws.say(f"   reusing {have[t]} ({t})")
            ids.append(have[t])
        else:
            ids.append(aws.launch(c, cfg, t, net, sgs.instance, ami, root))
    aws.say("==> 5. Wait for SSM")
    aws.wait_ssm_online(c, ids)
    return ids


def bench(c: aws.Clients, cfg: Config) -> None:
    have = aws.find_instances(c, cfg)
    if cfg.new_type not in have or cfg.old_type not in have:
        raise aws.DemoError("instances missing; run ./run.sh first")
    info = aws.type_info(c, cfg)
    ids = [have[cfg.new_type], have[cfg.old_type]]
    aws.say("==> 6. Benchmark on both at once (SSM Run Command)")
    out = aws.run_bench(c, cfg, ids)
    amis = aws.image_ids(c, ids)
    new = parse(out[ids[0]], cfg.new_type, ids[0], info[cfg.new_type].vcpus)
    old = parse(out[ids[1]], cfg.old_type, ids[1], info[cfg.old_type].vcpus)
    # frozen results: record the AMI on new copies rather than mutating the parsed ones
    new = replace(new, ami=amis.get(ids[0], "unknown"))
    old = replace(old, ami=amis.get(ids[1], "unknown"))
    RESULTS.parent.mkdir(exist_ok=True)
    RESULTS.write_text(to_json(new, old, cfg.region))
    aws.say("==> 7. Results")
    aws.say(render_table(new, old, cfg.region))
    aws.say(f"   saved {RESULTS.relative_to(RESULTS.parents[1])}")


def verify(c: aws.Clients | None, cfg: Config) -> bool:
    """The saved table has Triad for both types; with clients, also list instance states."""
    if not RESULTS.exists():
        aws.say("FAIL no results yet: run ./run.sh")
        return False
    new, old, region = from_json(RESULTS.read_text())
    aws.say(render_table(new, old, region))
    triad = pct(new.rate(Kernel.TRIAD), old.rate(Kernel.TRIAD))
    ok = new.rate(Kernel.TRIAD) > 0 and old.rate(Kernel.TRIAD) > 0
    aws.say(
        f"{'PASS' if ok else 'FAIL'} Triad {new.instance_type} {new.rate(Kernel.TRIAD):,.0f} MB/s "
        f"vs {old.instance_type} {old.rate(Kernel.TRIAD):,.0f} MB/s ({triad:+.1f}%)"
    )
    if c is not None:
        aws.say("==> Instances tagged demo=R061")
        for iid, t, state in aws.instance_states(c, cfg):
            aws.say(f"   {iid}  {t:<14}{state}")
    return ok


def main(argv: Sequence[str] | None = None) -> int:
    d = Config()
    p = argparse.ArgumentParser(prog="r061")
    p.add_argument(
        "command", choices=["plan", "up", "bench", "verify", "teardown", "sweep", "check"]
    )
    p.add_argument("--region", default=d.region)
    p.add_argument("--az", default=d.availability_zone)
    p.add_argument("--new-type", default=d.new_type)
    p.add_argument("--old-type", default=d.old_type)
    p.add_argument("--prefix", default=d.name_prefix)
    p.add_argument("--elements", type=int, default=d.stream_elements)
    p.add_argument("--max-lifetime", type=int, default=d.max_lifetime_minutes)
    ns = p.parse_args(argv)
    try:
        cfg = _config(ns)
        if ns.command == "plan":
            aws.say(plan_text(cfg))
            aws.say("PASS config valid; dry run created nothing")
            return 0
        c = aws.clients(cfg)
        match ns.command:
            case "up":
                up(c, cfg)
                return 0
            case "bench":
                bench(c, cfg)
                return 0
            case "verify":
                return 0 if verify(c, cfg) else 1
            case "teardown":
                aws.teardown(c, cfg)
                aws.say("==> Sweep: anything left with tag demo=R061 or the prefix?")
                return 1 if aws.sweep(c, cfg) else 0
            case "sweep":
                return 1 if aws.sweep(c, cfg) else 0
            case "check":  # read-only: one "kind: id" line per leftover, nothing deleted
                for line in aws.leftovers(c, cfg):
                    aws.say(line)
                return 0
            case _:
                return 2
    except (ConfigError, ParseError, aws.DemoError) as e:
        aws.eprint(f"ERROR {e}")
        return 1
    except (ClientError, BotoCoreError) as e:
        aws.eprint(f"ERROR AWS call failed: {e}")
        return 1


if __name__ == "__main__":
    sys.exit(main())
