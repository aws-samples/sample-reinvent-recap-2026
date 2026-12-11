# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Command line for the shell scripts: up, assess, report, down, slr-down, leftovers."""

import argparse
import json
import sys
import time
from collections.abc import Sequence
from pathlib import Path
from typing import Final

import boto3
from botocore.exceptions import ClientError
from pydantic import BaseModel, ConfigDict

from r094.assurance import Assurance, DemoError, error_code
from r094.config import ASSURANCE_REGIONS, DemoConfig, load_config
from r094.findings import SampleResources, Snapshot, diff, finding_resources, rank, verdict

SLR_NAME: Final[str] = "AWSServiceRoleForAssurance"
ASSURANCE_PRINCIPAL: Final[str] = "assurance.amazonaws.com"


class State(BaseModel):
    """What `up` learned, kept for teardown: did the service-linked role exist before the demo?"""

    model_config = ConfigDict(frozen=True)

    environment_arn: str
    slr_existed_before: bool
    evidence_location: str = ""


def read_outputs(path: Path, stack: str) -> SampleResources:
    """The sample resource identifiers from `cdk deploy --outputs-file`."""
    hint = "run ./run.sh --prepare to deploy the stack and write it"
    if not path.is_file():
        raise DemoError(f"{path} not found; {hint}")
    data: dict[str, dict[str, str]] = json.loads(path.read_text(encoding="utf-8"))
    out = data.get(stack)
    if out is None or not {"BucketName", "SecurityGroupId", "TopicArn"} <= out.keys():
        raise DemoError(f"{path} has no complete outputs for stack {stack}; {hint}")
    return SampleResources(
        bucket_name=out["BucketName"],
        security_group_id=out["SecurityGroupId"],
        topic_arn=out["TopicArn"],
    )


def slr_exists(session: boto3.Session) -> bool:
    try:
        session.client("iam").get_role(RoleName=SLR_NAME)
    except ClientError as err:
        if error_code(err) == "NoSuchEntity":
            return False
        raise
    return True


def print_snapshot(snap: Snapshot, sample: SampleResources) -> None:
    ranked = rank(snap.findings)
    print(f"\n=== {snap.label}: assessment {snap.assessment_id} ===")
    print("Control status:")
    for r in snap.requirements:
        print(f"  {r.control_id:<6} {r.control_status:<16} {r.requirement_id:<10} {r.status}")
    print(f"Findings, ranked ({len(ranked)} open):")
    for n, f in enumerate(ranked, 1):
        names = finding_resources(f, snap.requirements, sample)
        print(f"  #{n} [{f.priority}] {f.control_id} {f.title}")
        if names:
            print(f"      resource: {', '.join(names)}")
        if f.description:
            text = " ".join(f.description.split())
            print(f"      remediation: {text[:400]}{'...' if len(text) > 400 else ''}")
    if not ranked:
        print("  (none)")


def cmd_up(cfg: DemoConfig, session: boto3.Session, state_dir: Path, outputs: Path) -> int:
    a = Assurance(client=session.client("assurance"), cfg=cfg)
    sample = read_outputs(outputs, cfg.stack_name)
    state_file = state_dir / "state.json"
    existed = slr_exists(session)
    if state_file.is_file():
        existed = State.model_validate_json(
            state_file.read_text(encoding="utf-8")
        ).slr_existed_before
    state_dir.mkdir(parents=True, exist_ok=True)
    # Record the role's prior existence before CreateEnvironment creates it, so a crash in
    # between cannot make teardown mistake a demo-created role for a pre-existing one.
    if not state_file.is_file():
        state = State(environment_arn="", slr_existed_before=existed)
        state_file.write_text(state.model_dump_json(indent=2), encoding="utf-8")
    env_arn = a.ensure_environment()
    state = State(environment_arn=env_arn, slr_existed_before=existed)
    state_file.write_text(state.model_dump_json(indent=2), encoding="utf-8")
    a.ensure_framework(env_arn)
    a.ensure_project(env_arn)
    a.wait_discovery(env_arn, sample.ids())
    a.ensure_enabled(env_arn)
    state = State(
        environment_arn=env_arn,
        slr_existed_before=existed,
        evidence_location=a.evidence_location(env_arn),
    )
    state_file.write_text(state.model_dump_json(indent=2), encoding="utf-8")
    print(
        f"ready: framework {cfg.framework} {cfg.framework_version} enabled in project {cfg.project}"
    )
    return 0


def cmd_assess(
    cfg: DemoConfig, session: boto3.Session, state_dir: Path, outputs: Path, label: str
) -> int:
    a = Assurance(client=session.client("assurance"), cfg=cfg)
    env_arn = a.find_environment()
    if env_arn is None:
        raise DemoError("no environment yet; run ./run.sh --prepare first")
    sample = read_outputs(outputs, cfg.stack_name)
    assessment_id = a.run_assessment(env_arn)
    snap = a.snapshot(env_arn, assessment_id, label)
    (state_dir / f"{label}.json").write_text(snap.model_dump_json(indent=2), encoding="utf-8")
    print_snapshot(snap, sample)
    return 0


def cmd_report(cfg: DemoConfig, state_dir: Path, outputs: Path) -> int:
    sample = read_outputs(outputs, cfg.stack_name)
    before = Snapshot.model_validate_json((state_dir / "before.json").read_text(encoding="utf-8"))
    after = Snapshot.model_validate_json((state_dir / "after.json").read_text(encoding="utf-8"))
    d = diff(before, after)
    print("\n=== Findings diff (before fix -> after fix) ===")
    for f in d.closed:
        print(f"  CLOSED     [{f.priority}] {f.control_id} {f.title}")
    for r in d.now_met:
        print(f"  NOW MET    {r}")
    for f in d.still_open:
        print(f"  STILL OPEN [{f.priority}] {f.control_id} {f.title}")
    for f in d.new:
        print(f"  NEW        [{f.priority}] {f.control_id} {f.title}")
    v = verdict(before, after, sample)
    for line in v.lines:
        print(f"  {line}")
    print("VERDICT: WORKING" if v.passed else "VERDICT: NOT WORKING")
    return 0 if v.passed else 1


def cmd_down(cfg: DemoConfig, session: boto3.Session) -> int:
    Assurance(client=session.client("assurance"), cfg=cfg).teardown()
    return 0


def environments_anywhere(session: boto3.Session) -> list[str]:
    """Every Assurance environment in the account, in every Region the service runs in."""
    found: list[str] = []
    for region in ASSURANCE_REGIONS:
        client = session.client("assurance", region_name=region)
        for page in client.get_paginator("list_environments").paginate():
            found += [f"{region}:{e['environmentName']}" for e in page["environments"]]
    return found


def cmd_slr_down(session: boto3.Session, state_dir: Path) -> int:
    """Delete AWSServiceRoleForAssurance only if the demo created it and nothing else uses it."""
    state_file = state_dir / "state.json"
    if not slr_exists(session):
        print(f"{SLR_NAME}: not found")
        return 0
    if not state_file.is_file():
        print(f"{SLR_NAME}: kept (no state file, so the demo cannot tell whether it created it)")
        return 0
    if State.model_validate_json(state_file.read_text(encoding="utf-8")).slr_existed_before:
        print(f"{SLR_NAME}: kept (it existed before the demo)")
        return 0
    others = environments_anywhere(session)
    for _ in range(20):  # DeleteEnvironment finishes in the background
        if not others:
            break
        print(f"still cooking: waiting for {', '.join(others)} to go away")
        time.sleep(30)
        others = environments_anywhere(session)
    if others:
        print(f"{SLR_NAME}: kept (environments still exist: {', '.join(others)})")
        return 1
    iam = session.client("iam")
    task = iam.delete_service_linked_role(RoleName=SLR_NAME)["DeletionTaskId"]
    for _ in range(40):
        st = iam.get_service_linked_role_deletion_status(DeletionTaskId=task)
        if st["Status"] in ("SUCCEEDED", "FAILED"):
            print(f"{SLR_NAME}: deletion {st['Status']}")
            reason = st.get("Reason", {}).get("Reason", "")
            if reason:
                print(f"    reason: {reason}")
            return 0 if st["Status"] == "SUCCEEDED" else 1
        time.sleep(15)
    print(f"{SLR_NAME}: deletion still in progress (task {task})")
    return 1


def cmd_leftovers(cfg: DemoConfig, session: boto3.Session, state_dir: Path) -> int:
    """Print one line per Assurance-side leftover; exit 1 if any."""
    left: list[str] = []
    for env in environments_anywhere(session):
        if env.split(":", 1)[1].startswith(cfg.stack_prefix):
            left.append(f"Assurance environment {env}")
    recorders = session.client("config").describe_configuration_recorders()[
        "ConfigurationRecorders"
    ]
    names = [
        r.get("name", "?") for r in recorders if r.get("servicePrincipal") == ASSURANCE_PRINCIPAL
    ]
    for name in names:
        if left:
            left.append(f"AWS Config service-linked recorder {name}")
        else:
            # Assurance deletes its recorder minutes after the last environment goes away.
            print(f"PENDING: AWS Config service-linked recorder {name} (deleted in the background)")
    state_file = state_dir / "state.json"
    if slr_exists(session):
        kept = (
            state_file.is_file()
            and State.model_validate_json(state_file.read_text(encoding="utf-8")).slr_existed_before
        )
        if not kept:
            left.append(f"IAM role {SLR_NAME}")
    for line in left:
        print(f"LEFT: {line}")
    if not left:
        recorder = "" if names else "Assurance Config recorder, "
        print(
            f"none: Assurance environments r094*, {recorder}{SLR_NAME} (or it pre-dated the demo)"
        )
    return 1 if left else 0


def main(argv: Sequence[str] | None = None) -> int:
    p = argparse.ArgumentParser(prog="r094")
    p.add_argument("--config", type=Path, default=None)
    p.add_argument("--state-dir", type=Path, default=Path(".r094-state"))
    sub = p.add_subparsers(dest="cmd", required=True)
    for name in ("up", "assess", "report"):
        sp = sub.add_parser(name)
        sp.add_argument("--outputs", type=Path, required=True)
        if name == "assess":
            sp.add_argument("--label", choices=("before", "after"), required=True)
    for name in ("down", "slr-down", "leftovers"):
        sub.add_parser(name)
    args = p.parse_args(argv)
    cfg = load_config(args.config)
    state_dir: Path = args.state_dir
    state_dir.mkdir(parents=True, exist_ok=True)
    session = boto3.Session(profile_name=cfg.profile or None, region_name=cfg.region)
    try:
        match args.cmd:
            case "up":
                return cmd_up(cfg, session, state_dir, args.outputs)
            case "assess":
                return cmd_assess(cfg, session, state_dir, args.outputs, args.label)
            case "report":
                return cmd_report(cfg, state_dir, args.outputs)
            case "down":
                return cmd_down(cfg, session)
            case "slr-down":
                return cmd_slr_down(session, state_dir)
            case "leftovers":
                return cmd_leftovers(cfg, session, state_dir)
            case _:
                raise DemoError(f"unknown command {args.cmd}")
    except DemoError as err:
        print(f"ERROR {err}", file=sys.stderr)
        return 2
    except ClientError as err:
        print(f"ERROR AWS {error_code(err)}: {err}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
