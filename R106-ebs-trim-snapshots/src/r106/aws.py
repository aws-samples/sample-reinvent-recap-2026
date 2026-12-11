# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Every AWS call the demo makes: EC2, EBS direct APIs, SSM Run Command and IAM (boto3)."""

from __future__ import annotations

import json
import sys
import time
from collections.abc import Callable, Iterable, Mapping, Sequence
from dataclasses import dataclass
from functools import partial
from typing import TYPE_CHECKING, Final, cast

import boto3
from botocore.exceptions import ClientError, WaiterError

from r106.blocks import SnapshotSize, VolumeRow
from r106.config import (
    AMI_PARAMETER,
    DEMO_TAG_KEY,
    DEMO_TAG_VALUE,
    ENDPOINT_SERVICES,
    SSM_POLICY_ARN,
    Config,
    Trim,
)

if TYPE_CHECKING:
    from mypy_boto3_ebs import EBSClient
    from mypy_boto3_ec2 import EC2Client
    from mypy_boto3_ec2.literals import InstanceTypeType, ResourceTypeType
    from mypy_boto3_ec2.type_defs import (
        FilterTypeDef,
        IpPermissionOutputTypeDef,
        TagSpecificationTypeDef,
        TagTypeDef,
        VolumeTypeDef,
    )
    from mypy_boto3_iam import IAMClient
    from mypy_boto3_iam.type_defs import TagTypeDef as IamTagTypeDef
    from mypy_boto3_ssm import SSMClient

DEVICES: Final[Mapping[Trim, str]] = {Trim.DISABLED: "/dev/sdf", Trim.ENABLED: "/dev/sdg"}
LIVE_INSTANCE_STATES: Final[tuple[str, ...]] = ("pending", "running", "stopping", "stopped")


class DemoError(RuntimeError):
    """A step failed; the message says which and what to do."""


@dataclass(frozen=True, slots=True)
class Clients:
    ec2: EC2Client
    ebs: EBSClient
    ssm: SSMClient
    iam: IAMClient


def clients(cfg: Config) -> Clients:
    s = boto3.Session(region_name=cfg.region)
    return Clients(s.client("ec2"), s.client("ebs"), s.client("ssm"), s.client("iam"))


def say(msg: str) -> None:
    print(msg, flush=True)


def _tags(cfg: Config, name: str, kind: ResourceTypeType) -> list[TagSpecificationTypeDef]:
    tags: list[TagTypeDef] = [
        {"Key": DEMO_TAG_KEY, "Value": DEMO_TAG_VALUE},
        {"Key": "Name", "Value": name},
    ]
    return [{"ResourceType": kind, "Tags": tags}]


def _demo_filter(name: str | None = None) -> list[FilterTypeDef]:
    f: list[FilterTypeDef] = [{"Name": f"tag:{DEMO_TAG_KEY}", "Values": [DEMO_TAG_VALUE]}]
    if name is not None:
        f.append({"Name": "tag:Name", "Values": [name]})
    return f


def _owned_filter(cfg: Config) -> list[FilterTypeDef]:
    """Tag demo=R106 AND a Name that starts with this run's prefix: what teardown may delete."""
    return _demo_filter(cfg.name_pattern)


def has_demo_tag(tags: Iterable[Mapping[str, object]]) -> bool:
    """True when the EC2 or IAM tag list carries demo=R106."""
    return any(t.get("Key") == DEMO_TAG_KEY and t.get("Value") == DEMO_TAG_VALUE for t in tags)


# ---------------------------------------------------------------- infrastructure


def ensure_role(c: Clients, cfg: Config) -> None:
    """Instance role with only AmazonSSMManagedInstanceCore, plus its instance profile.

    An existing role or profile with the same name is reused only if it carries demo=R106;
    otherwise it belongs to someone else and the run stops before changing it.
    """
    trust = {
        "Version": "2012-10-17",
        "Statement": [
            {
                "Effect": "Allow",
                "Principal": {"Service": "ec2.amazonaws.com"},
                "Action": "sts:AssumeRole",
            }
        ],
    }
    tags: list[IamTagTypeDef] = [{"Key": DEMO_TAG_KEY, "Value": DEMO_TAG_VALUE}]
    try:
        role = c.iam.get_role(RoleName=cfg.role_name)["Role"]
        if not has_demo_tag(role.get("Tags", [])):
            raise DemoError(
                f"IAM role {cfg.role_name} exists without tag demo=R106; "
                "it is not this demo's. Pick another namePrefix in config.yaml"
            )
    except c.iam.exceptions.NoSuchEntityException:
        c.iam.create_role(
            RoleName=cfg.role_name, AssumeRolePolicyDocument=json.dumps(trust), Tags=tags
        )
        say(f"   created IAM role {cfg.role_name}")
    c.iam.attach_role_policy(RoleName=cfg.role_name, PolicyArn=SSM_POLICY_ARN)
    try:
        prof = c.iam.get_instance_profile(InstanceProfileName=cfg.profile_name)
        if not has_demo_tag(prof["InstanceProfile"].get("Tags", [])):
            raise DemoError(
                f"instance profile {cfg.profile_name} exists without tag demo=R106; "
                "it is not this demo's. Pick another namePrefix in config.yaml"
            )
        roles = [r["RoleName"] for r in prof["InstanceProfile"]["Roles"]]
    except c.iam.exceptions.NoSuchEntityException:
        c.iam.create_instance_profile(InstanceProfileName=cfg.profile_name, Tags=tags)
        roles = []
        say(f"   created instance profile {cfg.profile_name}")
    if cfg.role_name not in roles:
        c.iam.add_role_to_instance_profile(
            InstanceProfileName=cfg.profile_name, RoleName=cfg.role_name
        )


def default_network(c: Clients, cfg: Config) -> tuple[str, str]:
    """(VPC ID, subnet ID) of the default VPC's subnet in the configured AZ."""
    vpcs = c.ec2.describe_vpcs(Filters=[{"Name": "isDefault", "Values": ["true"]}])["Vpcs"]
    if not vpcs:
        raise DemoError(f"No default VPC in {cfg.region}. Create one: aws ec2 create-default-vpc")
    vpc = vpcs[0]["VpcId"]
    subnets = c.ec2.describe_subnets(
        Filters=[
            {"Name": "vpc-id", "Values": [vpc]},
            {"Name": "availability-zone", "Values": [cfg.availability_zone]},
            {"Name": "default-for-az", "Values": ["true"]},
        ]
    )["Subnets"]
    if not subnets:
        raise DemoError(f"No default subnet in {cfg.availability_zone}")
    return vpc, subnets[0]["SubnetId"]


def other_workloads(c: Clients, cfg: Config, vpc: str) -> list[str]:
    """Network interfaces in the VPC that are not this demo's (none of their groups is ours).

    The SSM endpoints use private DNS, which applies to the whole VPC: while they exist, every
    other resource in the VPC that calls SSM is sent to them and refused by the security group.
    """
    others: list[str] = []
    pages = c.ec2.get_paginator("describe_network_interfaces").paginate(
        Filters=[{"Name": "vpc-id", "Values": [vpc]}]
    )
    for page in pages:
        for eni in page["NetworkInterfaces"]:
            if not any(g.get("GroupName") == cfg.sg_name for g in eni.get("Groups", [])):
                others.append(eni["NetworkInterfaceId"])
    return others


def _is_https_self(r: IpPermissionOutputTypeDef, sg: str) -> bool:
    pairs = r.get("UserIdGroupPairs", [])
    return (
        r.get("IpProtocol") == "tcp"
        and r.get("FromPort") == 443
        and r.get("ToPort") == 443
        and not r.get("IpRanges")
        and not r.get("Ipv6Ranges")
        and not r.get("PrefixListIds")
        and len(pairs) == 1
        and pairs[0].get("GroupId") == sg
    )


def egress_is_narrowed(rules: Sequence[IpPermissionOutputTypeDef], sg: str) -> bool:
    """True when the only egress rule is tcp 443 to members of this same group."""
    return len(rules) == 1 and _is_https_self(rules[0], sg)


def ensure_ingress(c: Clients, sg: str, rules: Sequence[IpPermissionOutputTypeDef]) -> None:
    """Add tcp 443 from this group if an adopted group lost it (the endpoints need it)."""
    for r in rules:
        if (
            r.get("IpProtocol") == "tcp"
            and r.get("FromPort") == 443
            and r.get("ToPort") == 443
            and any(p.get("GroupId") == sg for p in r.get("UserIdGroupPairs", []))
        ):
            return
    c.ec2.authorize_security_group_ingress(
        GroupId=sg,
        IpPermissions=[
            {
                "IpProtocol": "tcp",
                "FromPort": 443,
                "ToPort": 443,
                "UserIdGroupPairs": [{"GroupId": sg}],
            }
        ],
    )
    say(f"   security group {sg}: restored ingress tcp 443 within the group")


def restrict_egress(c: Clients, sg: str) -> None:
    """Replace the default allow-all egress with tcp 443 to this group (instance -> endpoints).

    Security groups do not filter DNS, NTP or instance metadata (link-local AWS services).
    """
    rules = c.ec2.describe_security_groups(GroupIds=[sg])["SecurityGroups"][0].get(
        "IpPermissionsEgress", []
    )
    if egress_is_narrowed(rules, sg):
        return
    if rules:
        c.ec2.revoke_security_group_egress(GroupId=sg, IpPermissions=rules)
    c.ec2.authorize_security_group_egress(
        GroupId=sg,
        IpPermissions=[
            {
                "IpProtocol": "tcp",
                "FromPort": 443,
                "ToPort": 443,
                "UserIdGroupPairs": [{"GroupId": sg}],
            }
        ],
    )
    say(f"   security group {sg}: egress narrowed to tcp 443 within the group")


def ensure_security_group(c: Clients, cfg: Config, vpc: str) -> str:
    """Ingress and egress are both tcp 443 within this group only (instance <-> endpoints)."""
    found = c.ec2.describe_security_groups(
        Filters=[
            {"Name": "vpc-id", "Values": [vpc]},
            {"Name": "group-name", "Values": [cfg.sg_name]},
        ]
    )["SecurityGroups"]
    if found:
        group = found[0]
        if not has_demo_tag(group.get("Tags", [])):
            raise DemoError(
                f"security group {cfg.sg_name} ({group['GroupId']}) exists without tag "
                "demo=R106; it is not this demo's. Pick another namePrefix in config.yaml"
            )
        ensure_ingress(c, group["GroupId"], group.get("IpPermissions", []))
        restrict_egress(c, group["GroupId"])
        return group["GroupId"]
    sg = c.ec2.create_security_group(
        GroupName=cfg.sg_name,
        Description="R106 demo: HTTPS from this group only, for the SSM endpoints",
        VpcId=vpc,
        TagSpecifications=_tags(cfg, cfg.sg_name, "security-group"),
    )["GroupId"]
    c.ec2.authorize_security_group_ingress(
        GroupId=sg,
        IpPermissions=[
            {
                "IpProtocol": "tcp",
                "FromPort": 443,
                "ToPort": 443,
                "UserIdGroupPairs": [{"GroupId": sg}],
            }
        ],
    )
    restrict_egress(c, sg)
    say(f"   created security group {sg} (tcp 443 in and out, within the group only)")
    return sg


def ensure_endpoints(c: Clients, cfg: Config, vpc: str, subnet: str, sg: str) -> None:
    """Interface endpoints so SSM Agent works with no public IP and no NAT gateway."""
    for svc in ENDPOINT_SERVICES:
        name = cfg.endpoint_name(svc)
        live = c.ec2.describe_vpc_endpoints(
            Filters=[
                *_demo_filter(name),
                {"Name": "vpc-endpoint-state", "Values": ["pending", "available"]},
            ]
        )["VpcEndpoints"]
        if live:
            continue
        ep = c.ec2.create_vpc_endpoint(
            VpcEndpointType="Interface",
            VpcId=vpc,
            ServiceName=f"com.amazonaws.{cfg.region}.{svc}",
            SubnetIds=[subnet],
            SecurityGroupIds=[sg],
            PrivateDnsEnabled=True,
            TagSpecifications=_tags(cfg, name, "vpc-endpoint"),
        )["VpcEndpoint"]
        say(f"   created VPC endpoint {ep['VpcEndpointId']} for {svc}")


def find_instance(c: Clients, cfg: Config) -> str | None:
    res = c.ec2.describe_instances(
        Filters=[
            *_demo_filter(cfg.instance_name),
            {"Name": "instance-state-name", "Values": list(LIVE_INSTANCE_STATES)},
        ]
    )["Reservations"]
    ids = [i["InstanceId"] for r in res for i in r["Instances"]]
    return ids[0] if ids else None


def ensure_instance(c: Clients, cfg: Config, subnet: str, sg: str) -> str:
    """t4g.micro (Nitro, Graviton) on Amazon Linux 2023, private IP only, IMDSv2, encrypted root."""
    existing = find_instance(c, cfg)
    if existing:
        say(f"   reusing instance {existing}")
        return existing
    ami = c.ssm.get_parameter(Name=AMI_PARAMETER)["Parameter"]["Value"]
    image = c.ec2.describe_images(ImageIds=[ami])["Images"][0]
    if image.get("ImageOwnerAlias") != "amazon":
        raise DemoError(f"{ami} from {AMI_PARAMETER} is not owned by Amazon; not launching it")
    say(f"   AMI {ami}: {image.get('Name', '?')}")
    root_device = image["RootDeviceName"]
    for attempt in range(12):
        try:
            iid = c.ec2.run_instances(
                ImageId=ami,
                InstanceType=cast("InstanceTypeType", cfg.instance_type),
                MinCount=1,
                MaxCount=1,
                IamInstanceProfile={"Name": cfg.profile_name},
                NetworkInterfaces=[
                    {
                        "DeviceIndex": 0,
                        "SubnetId": subnet,
                        "Groups": [sg],
                        "AssociatePublicIpAddress": False,
                    }
                ],
                MetadataOptions={"HttpTokens": "required", "HttpEndpoint": "enabled"},
                BlockDeviceMappings=[
                    {
                        "DeviceName": root_device,
                        "Ebs": {"Encrypted": True, "DeleteOnTermination": True},
                    }
                ],
                TagSpecifications=[
                    *_tags(cfg, cfg.instance_name, "instance"),
                    *_tags(cfg, f"{cfg.instance_name}-root", "volume"),
                ],
            )["Instances"][0]["InstanceId"]
            say(f"   launched {iid} ({cfg.instance_type}, {ami}, no public IP)")
            return iid
        except ClientError as e:
            # A new instance profile takes a few seconds to become usable by EC2.
            if "iamInstanceProfile" not in str(e) and "instance profile" not in str(e).lower():
                raise
            if attempt == 11:
                raise DemoError("instance profile still not usable after 2 minutes") from e
            time.sleep(10)
    raise DemoError("unreachable")


def wait_ssm_online(c: Clients, iid: str, minutes: int = 10) -> None:
    c.ec2.get_waiter("instance_running").wait(InstanceIds=[iid])
    deadline = time.monotonic() + minutes * 60
    while time.monotonic() < deadline:
        info = c.ssm.describe_instance_information(
            Filters=[{"Key": "InstanceIds", "Values": [iid]}]
        )["InstanceInformationList"]
        if info and info[0].get("PingStatus") == "Online":
            say(f"   SSM Agent on {iid} is Online")
            return
        say("   still cooking: waiting for SSM Agent to register through the VPC endpoints")
        time.sleep(15)
    raise DemoError(f"SSM Agent on {iid} not Online after {minutes} min (check the endpoints)")


def ensure_infra(c: Clients, cfg: Config) -> str:
    vpc, subnet = default_network(c, cfg)
    others = other_workloads(c, cfg, vpc)
    if others:
        shown = ", ".join(others[:5]) + (" ..." if len(others) > 5 else "")
        raise DemoError(
            f"the default VPC {vpc} has {len(others)} network interface(s) that are not this "
            f"demo's ({shown}). The SSM endpoints' private DNS would cut their SSM access until "
            "teardown. Use a Region or account where the default VPC is empty. Nothing was created"
        )
    ensure_role(c, cfg)
    sg = ensure_security_group(c, cfg, vpc)
    ensure_endpoints(c, cfg, vpc, subnet, sg)
    iid = ensure_instance(c, cfg, subnet, sg)
    wait_ssm_online(c, iid)
    return iid


# ---------------------------------------------------------------- volumes and snapshots


def find_volumes(c: Clients, cfg: Config) -> dict[Trim, VolumeTypeDef]:
    out: dict[Trim, VolumeTypeDef] = {}
    for trim in Trim:
        vols = c.ec2.describe_volumes(Filters=_demo_filter(cfg.volume_name(trim)))["Volumes"]
        if len(vols) > 1:
            raise DemoError(f"{len(vols)} volumes named {cfg.volume_name(trim)}; run ./teardown.sh")
        if vols:
            out[trim] = vols[0]
    return out


def trim_state(vol: VolumeTypeDef) -> str:
    """TrimState lives on the attachment; an unattached volume has none."""
    atts = vol.get("Attachments", [])
    return str(atts[0].get("TrimState", "-")) if atts else "(not attached)"


def print_volumes(vols: Mapping[Trim, VolumeTypeDef], cfg: Config) -> None:
    say(f"   {'name':<14}{'volume':<24}{'type':<6}{'TrimOnAttach':<14}TrimState")
    for trim, v in vols.items():
        say(
            f"   {cfg.volume_name(trim):<14}{v['VolumeId']:<24}{v['VolumeType']:<6}"
            f"{v.get('TrimOnAttach', '-'):<14}{trim_state(v)}"
        )


def create_volumes(c: Clients, cfg: Config) -> dict[Trim, str]:
    """Two identical gp3 volumes; only TrimOnAttach differs."""
    if find_volumes(c, cfg):
        raise DemoError("demo volumes already exist; run ./run.sh --finish or ./teardown.sh")
    ids: dict[Trim, str] = {}
    for trim in Trim:
        ids[trim] = c.ec2.create_volume(
            AvailabilityZone=cfg.availability_zone,
            Size=cfg.volume_size_gib,
            VolumeType="gp3",
            Encrypted=True,
            TrimOnAttach=trim.value,
            TagSpecifications=_tags(cfg, cfg.volume_name(trim), "volume"),
        )["VolumeId"]
    c.ec2.get_waiter("volume_available").wait(VolumeIds=list(ids.values()))
    return ids


def attach_volumes(c: Clients, iid: str, ids: Mapping[Trim, str]) -> None:
    for trim, vol in ids.items():
        c.ec2.attach_volume(VolumeId=vol, InstanceId=iid, Device=DEVICES[trim])
    c.ec2.get_waiter("volume_in_use").wait(
        VolumeIds=list(ids.values()),
        Filters=[{"Name": "attachment.status", "Values": ["attached"]}],
    )


def run_on_instance(c: Clients, iid: str, commands: Sequence[str], timeout_s: int = 1800) -> str:
    """AWS-RunShellScript, waits for the result and returns stdout (raises on failure)."""
    cmd = c.ssm.send_command(
        InstanceIds=[iid],
        DocumentName="AWS-RunShellScript",
        Parameters={"commands": list(commands), "executionTimeout": [str(timeout_s)]},
        TimeoutSeconds=600,
    )["Command"]["CommandId"]
    deadline = time.monotonic() + timeout_s + 60
    while time.monotonic() < deadline:
        time.sleep(5)
        try:
            inv = c.ssm.get_command_invocation(CommandId=cmd, InstanceId=iid)
        except c.ssm.exceptions.InvocationDoesNotExist:
            continue
        status = inv["Status"]
        if status in ("Pending", "InProgress", "Delayed"):
            continue
        out = inv.get("StandardOutputContent", "")
        if status != "Success":
            err = inv.get("StandardErrorContent", "")
            raise DemoError(f"Run Command {cmd} ended {status}:\n{out}\n{err}")
        return out
    raise DemoError(f"Run Command {cmd} did not finish in {timeout_s} s")


def snapshot_volumes(c: Clients, cfg: Config, ids: Mapping[Trim, str], n: int) -> dict[Trim, str]:
    snaps = {
        trim: c.ec2.create_snapshot(
            VolumeId=vol,
            Description=f"R106 {cfg.snapshot_name(trim, n)}",
            TagSpecifications=_tags(cfg, cfg.snapshot_name(trim, n), "snapshot"),
        )["SnapshotId"]
        for trim, vol in ids.items()
    }
    say(f"   started {', '.join(snaps.values())}; waiting for completed")
    t0 = time.monotonic()
    try:
        c.ec2.get_waiter("snapshot_completed").wait(
            SnapshotIds=list(snaps.values()),
            WaiterConfig={"Delay": 15, "MaxAttempts": cfg.snapshot_wait_minutes * 4},
        )
    except WaiterError as e:
        raise DemoError(f"snapshots not completed in {cfg.snapshot_wait_minutes} min") from e
    say(f"   snapshot {n} of both volumes completed in {time.monotonic() - t0:.0f} s")
    return snaps


def find_snapshot(c: Clients, cfg: Config, trim: Trim, n: int) -> str:
    snaps = c.ec2.describe_snapshots(
        OwnerIds=["self"], Filters=_demo_filter(cfg.snapshot_name(trim, n))
    )["Snapshots"]
    done = [s["SnapshotId"] for s in snaps if s.get("State") == "completed"]
    if not done:
        raise DemoError(f"no completed snapshot named {cfg.snapshot_name(trim, n)}")
    return done[0]


def count_blocks(c: Clients, snapshot_id: str) -> SnapshotSize:
    """ListSnapshotBlocks pages through every block the snapshot holds (512 KiB each)."""
    blocks, size, token = 0, 0, ""
    while True:
        if token:
            page = c.ebs.list_snapshot_blocks(
                SnapshotId=snapshot_id, MaxResults=10000, NextToken=token
            )
        else:
            page = c.ebs.list_snapshot_blocks(SnapshotId=snapshot_id, MaxResults=10000)
        blocks += len(page.get("Blocks", []))
        size = page.get("BlockSize", size)
        token = page.get("NextToken", "")
        if not token:
            return SnapshotSize(snapshot_id, blocks, size)


def table_rows(c: Clients, cfg: Config) -> list[VolumeRow]:
    vols = find_volumes(c, cfg)
    rows: list[VolumeRow] = []
    for trim in Trim:
        v = vols.get(trim)
        if v is None:
            raise DemoError(f"volume {cfg.volume_name(trim)} not found; run ./run.sh first")
        rows.append(
            VolumeRow(
                name=cfg.volume_name(trim),
                volume_id=v["VolumeId"],
                trim_on_attach=str(v.get("TrimOnAttach", "-")),
                trim_state=trim_state(v),
                snap1=count_blocks(c, find_snapshot(c, cfg, trim, 1)),
                snap2=count_blocks(c, find_snapshot(c, cfg, trim, 2)),
            )
        )
    return rows


# ---------------------------------------------------------------- teardown and sweep


def _ignore_missing(e: ClientError) -> None:
    code = e.response.get("Error", {}).get("Code", "")
    if "NotFound" not in code and code != "NoSuchEntity":
        raise e


def teardown(c: Clients, cfg: Config) -> None:
    """Delete what carries tag demo=R106 AND a Name starting with the prefix. Safe to rerun."""
    iid = find_instance(c, cfg)
    if iid:
        say(f"   terminating {iid}")
        c.ec2.terminate_instances(InstanceIds=[iid])
        c.ec2.get_waiter("instance_terminated").wait(InstanceIds=[iid])
    snaps = c.ec2.describe_snapshots(OwnerIds=["self"], Filters=_owned_filter(cfg))["Snapshots"]
    for s in snaps:
        say(f"   deleting snapshot {s['SnapshotId']}")
        c.ec2.delete_snapshot(SnapshotId=s["SnapshotId"])
    vols = c.ec2.describe_volumes(Filters=_owned_filter(cfg))["Volumes"]
    # The root volume is already "deleting" (DeleteOnTermination); only wait for it to go.
    mine = [v["VolumeId"] for v in vols if v["State"] != "deleting"]
    if mine:
        c.ec2.get_waiter("volume_available").wait(VolumeIds=mine)
        for vid in mine:
            say(f"   deleting volume {vid}")
            c.ec2.delete_volume(VolumeId=vid)
    if vols:
        c.ec2.get_waiter("volume_deleted").wait(VolumeIds=[v["VolumeId"] for v in vols])
    eps = c.ec2.describe_vpc_endpoints(Filters=_owned_filter(cfg))["VpcEndpoints"]
    ep_ids = [e["VpcEndpointId"] for e in eps if e["State"].lower() not in ("deleted", "deleting")]
    if ep_ids:
        say(f"   deleting VPC endpoints {', '.join(ep_ids)}")
        c.ec2.delete_vpc_endpoints(VpcEndpointIds=ep_ids)
    _delete_sg(c, cfg)
    _delete_role(c, cfg)


def _delete_sg(c: Clients, cfg: Config) -> None:
    sgs = c.ec2.describe_security_groups(
        Filters=[{"Name": "group-name", "Values": [cfg.sg_name]}, *_demo_filter()]
    )["SecurityGroups"]
    for sg in sgs:
        # The endpoint network interfaces release the group a minute or two after deletion.
        for _ in range(40):
            try:
                c.ec2.delete_security_group(GroupId=sg["GroupId"])
                say(f"   deleted security group {sg['GroupId']}")
                break
            except ClientError as e:
                if e.response.get("Error", {}).get("Code") != "DependencyViolation":
                    raise
                say("   still cooking: endpoint network interfaces are releasing the group")
                time.sleep(15)
        else:
            raise DemoError(f"security group {sg['GroupId']} still in use; rerun ./teardown.sh")


def _run_ignoring_missing(steps: Sequence[Callable[[], object]]) -> None:
    for step in steps:
        try:
            step()
        except ClientError as e:
            _ignore_missing(e)


def _delete_role(c: Clients, cfg: Config) -> None:
    """Remove the instance profile and role, but only the ones tagged demo=R106.

    An untagged one with the same name is kept and the sweep reports it as left.
    """
    try:
        prof = c.iam.get_instance_profile(InstanceProfileName=cfg.profile_name)["InstanceProfile"]
    except c.iam.exceptions.NoSuchEntityException:
        prof = None
    if prof is not None and not has_demo_tag(prof.get("Tags", [])):
        say(f"   kept instance profile {cfg.profile_name}: no tag demo=R106, not this demo's")
    elif prof is not None:
        _run_ignoring_missing(
            [
                *(
                    partial(
                        c.iam.remove_role_from_instance_profile,
                        InstanceProfileName=cfg.profile_name,
                        RoleName=r["RoleName"],
                    )
                    for r in prof["Roles"]
                ),
                partial(c.iam.delete_instance_profile, InstanceProfileName=cfg.profile_name),
            ]
        )
        say(f"   deleted instance profile {cfg.profile_name}")

    try:
        role = c.iam.get_role(RoleName=cfg.role_name)["Role"]
    except c.iam.exceptions.NoSuchEntityException:
        return
    if not has_demo_tag(role.get("Tags", [])):
        say(f"   kept IAM role {cfg.role_name}: no tag demo=R106, not this demo's")
        return
    # DeleteRole refuses while any policy is attached, so detach and delete them all first.
    attached = [
        p["PolicyArn"]
        for page in c.iam.get_paginator("list_attached_role_policies").paginate(
            RoleName=cfg.role_name
        )
        for p in page["AttachedPolicies"]
        if "PolicyArn" in p
    ]
    inline = [
        n
        for page in c.iam.get_paginator("list_role_policies").paginate(RoleName=cfg.role_name)
        for n in page["PolicyNames"]
    ]
    _run_ignoring_missing(
        [
            *(
                partial(c.iam.detach_role_policy, RoleName=cfg.role_name, PolicyArn=arn)
                for arn in attached
            ),
            *(
                partial(c.iam.delete_role_policy, RoleName=cfg.role_name, PolicyName=n)
                for n in inline
            ),
            partial(c.iam.delete_role, RoleName=cfg.role_name),
        ]
    )
    say(f"   deleted IAM role {cfg.role_name}")


def sweep(c: Clients, cfg: Config) -> list[str]:
    """One line per resource type; returns the leftovers (empty list = clean)."""
    left: list[str] = []

    def report(kind: str, items: Sequence[str]) -> None:
        say(f"   {kind:<20}{', '.join(items) if items else 'none'}")
        left.extend(f"{kind}: {i}" for i in items)

    res = c.ec2.describe_instances(Filters=_owned_filter(cfg))["Reservations"]
    report(
        "instances (live)",
        [
            i["InstanceId"]
            for r in res
            for i in r["Instances"]
            if i["State"]["Name"] not in ("terminated", "shutting-down")
        ],
    )
    vols = c.ec2.describe_volumes(Filters=_owned_filter(cfg))["Volumes"]
    report("volumes", [v["VolumeId"] for v in vols])
    snaps = c.ec2.describe_snapshots(OwnerIds=["self"], Filters=_owned_filter(cfg))["Snapshots"]
    report("snapshots", [s["SnapshotId"] for s in snaps])
    eps = c.ec2.describe_vpc_endpoints(Filters=_owned_filter(cfg))["VpcEndpoints"]
    report("vpc endpoints", [e["VpcEndpointId"] for e in eps if e["State"].lower() != "deleted"])
    sgs = c.ec2.describe_security_groups(Filters=[{"Name": "group-name", "Values": [cfg.sg_name]}])
    report("security groups", [g["GroupId"] for g in sgs["SecurityGroups"]])
    enis = c.ec2.describe_network_interfaces(
        Filters=[{"Name": "group-name", "Values": [cfg.sg_name]}]
    )["NetworkInterfaces"]
    report("network interfaces", [n["NetworkInterfaceId"] for n in enis])
    keys = c.ec2.describe_key_pairs(
        Filters=[{"Name": "key-name", "Values": [f"{cfg.name_prefix}*"]}]
    )
    report("key pairs", [k.get("KeyName", "?") for k in keys["KeyPairs"]])
    iam_left: list[str] = []
    for kind, call in (
        ("role", lambda: c.iam.get_role(RoleName=cfg.role_name)),
        (
            "instance-profile",
            lambda: c.iam.get_instance_profile(InstanceProfileName=cfg.profile_name),
        ),
    ):
        try:
            call()
            iam_left.append(kind)
        except ClientError as e:
            _ignore_missing(e)
    report("iam", iam_left)
    return left


def eprint(msg: str) -> None:
    print(msg, file=sys.stderr, flush=True)
