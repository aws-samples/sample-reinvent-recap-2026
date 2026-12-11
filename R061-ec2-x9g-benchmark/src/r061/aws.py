# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Every AWS call the demo makes: EC2, SSM Run Command and IAM (boto3)."""

from __future__ import annotations

import base64
import json
import sys
import time
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass
from functools import partial
from pathlib import Path
from typing import TYPE_CHECKING, Final, cast

import boto3
from botocore.exceptions import ClientError

from r061.config import (
    AMI_PARAMETER,
    DEMO_TAG_KEY,
    DEMO_TAG_VALUE,
    INTERFACE_ENDPOINTS,
    SSM_POLICY_ARN,
    SUBNET_CIDR,
    VPC_CIDR,
    Config,
)

if TYPE_CHECKING:
    from mypy_boto3_ec2 import EC2Client
    from mypy_boto3_ec2.literals import InstanceTypeType, ResourceTypeType
    from mypy_boto3_ec2.type_defs import (
        FilterTypeDef,
        IpPermissionTypeDef,
        SecurityGroupRuleTypeDef,
        TagSpecificationTypeDef,
    )
    from mypy_boto3_iam import IAMClient
    from mypy_boto3_iam.type_defs import TagTypeDef as IamTagTypeDef
    from mypy_boto3_ssm import SSMClient

BENCH_DIR: Final[Path] = Path(__file__).resolve().parents[2] / "bench"
LIVE_INSTANCE_STATES: Final[tuple[str, ...]] = ("pending", "running", "stopping", "stopped")
# Launch errors that mean "this size cannot start here right now": a hard blocker, not a retry.
CAPACITY_CODES: Final[frozenset[str]] = frozenset(
    {
        "InsufficientInstanceCapacity",
        "Unsupported",
        "VcpuLimitExceeded",
        "InstanceLimitExceeded",
        "MaxSpotInstanceCountExceeded",
    }
)


class DemoError(RuntimeError):
    """A step failed; the message says which and what to do."""


@dataclass(frozen=True, slots=True)
class Clients:
    ec2: EC2Client
    ssm: SSMClient
    iam: IAMClient


@dataclass(frozen=True, slots=True)
class TypeInfo:
    instance_type: str
    vcpus: int
    memory_mib: int
    arch: str


@dataclass(frozen=True, slots=True)
class Network:
    vpc: str
    subnet: str
    route_table: str
    az: str


@dataclass(frozen=True, slots=True)
class SecurityGroups:
    """instance: no inbound rule. endpoints: tcp 443 in, from the instance group only."""

    instance: str
    endpoints: str


def clients(cfg: Config) -> Clients:
    s = boto3.Session(region_name=cfg.region)
    return Clients(s.client("ec2"), s.client("ssm"), s.client("iam"))


def say(msg: str) -> None:
    print(msg, flush=True)


def eprint(msg: str) -> None:
    print(msg, file=sys.stderr, flush=True)


def _tags(name: str, *kinds: ResourceTypeType) -> list[TagSpecificationTypeDef]:
    return [
        {
            "ResourceType": k,
            "Tags": [
                {"Key": DEMO_TAG_KEY, "Value": DEMO_TAG_VALUE},
                {"Key": "Name", "Value": name},
            ],
        }
        for k in kinds
    ]


def _demo_filter(*names: str) -> list[FilterTypeDef]:
    """Tag demo=R061, and when names are given, a Name tag equal to one of them."""
    f: list[FilterTypeDef] = [{"Name": f"tag:{DEMO_TAG_KEY}", "Values": [DEMO_TAG_VALUE]}]
    if names:
        f.append({"Name": "tag:Name", "Values": list(names)})
    return f


def _instance_names(cfg: Config) -> tuple[str, ...]:
    """Name tags on this prefix's instances, their root volumes and their interfaces."""
    return (cfg.instance_name(cfg.new_type), cfg.instance_name(cfg.old_type))


def _endpoint_names(cfg: Config) -> tuple[str, ...]:
    return tuple(cfg.endpoint_name(s) for s in (*INTERFACE_ENDPOINTS, "s3"))


def _code(e: ClientError) -> str:
    return str(e.response.get("Error", {}).get("Code", ""))


def _retry_eventual[T](call: Callable[[], T], attempts: int = 8) -> T:
    """EC2 is eventually consistent: a resource created a moment ago can answer NotFound."""
    for i in range(attempts):
        try:
            return call()
        except ClientError as e:
            if not _code(e).endswith(".NotFound") or i == attempts - 1:
                raise
            time.sleep(2)
    raise DemoError("unreachable")


def _ignoring(call: Callable[[], object], *codes: str) -> None:
    """Run call; swallow only the named error codes (rerunning a step is not an error)."""
    try:
        call()
    except ClientError as e:
        if _code(e) not in codes:
            raise


# ---------------------------------------------------------------- where and what


def common_azs(offerings: Mapping[str, Sequence[str]], types: Sequence[str]) -> list[str]:
    """AZs that offer every type, sorted. offerings maps instance type -> AZ names."""
    sets = [set(offerings.get(t, ())) for t in types]
    return sorted(set.intersection(*sets)) if sets else []


def offered_azs(c: Clients, cfg: Config) -> list[str]:
    """DescribeInstanceTypeOfferings (location type availability-zone) for both types."""
    types = [cfg.new_type, cfg.old_type]
    found: dict[str, list[str]] = {t: [] for t in types}
    pages = c.ec2.get_paginator("describe_instance_type_offerings").paginate(
        LocationType="availability-zone",
        Filters=[{"Name": "instance-type", "Values": types}],
    )
    for page in pages:
        for o in page["InstanceTypeOfferings"]:
            found[str(o["InstanceType"])].append(o["Location"])
    for t, azs in found.items():
        say(f"   {t:<14} offered in {', '.join(sorted(azs)) or 'no AZ'} ({cfg.region})")
    return common_azs(found, types)


def type_info(c: Clients, cfg: Config) -> dict[str, TypeInfo]:
    resp = c.ec2.describe_instance_types(
        InstanceTypes=[
            cast("InstanceTypeType", cfg.new_type),
            cast("InstanceTypeType", cfg.old_type),
        ]
    )
    out: dict[str, TypeInfo] = {}
    for it in resp["InstanceTypes"]:
        archs = it.get("ProcessorInfo", {}).get("SupportedArchitectures", [])
        out[str(it["InstanceType"])] = TypeInfo(
            instance_type=str(it["InstanceType"]),
            vcpus=it.get("VCpuInfo", {}).get("DefaultVCpus", 0),
            memory_mib=it.get("MemoryInfo", {}).get("SizeInMiB", 0),
            arch=",".join(str(a) for a in archs),
        )
    return out


def choose_az(cfg: Config, azs: Sequence[str]) -> str:
    """The configured AZ, or the first AZ that offers both types."""
    if cfg.availability_zone != "auto":
        if cfg.availability_zone not in azs:
            raise DemoError(f"{cfg.availability_zone} does not offer both types")
        return cfg.availability_zone
    if not azs:
        raise DemoError("no Availability Zone offers both types")
    return azs[0]


# ---------------------------------------------------------------- infrastructure


def ensure_network(c: Clients, cfg: Config, azs: Sequence[str]) -> Network:
    """A dedicated VPC for the run: one subnet, its own route table, no internet gateway.

    Nothing here touches the reader's default VPC or any other VPC. Teardown deletes it.
    """
    vpc = _ensure_vpc(c, cfg)
    subnet, az = _ensure_subnet(c, cfg, vpc, choose_az(cfg, azs))
    route_table = _ensure_route_table(c, cfg, vpc, subnet)
    for g in _group_ids(c, vpc, "default"):  # empty the VPC's default group (Security Hub EC2.2)
        _revoke_rules(c, g, _rules(c, g))
    return Network(vpc, subnet, route_table, az)


def _ensure_vpc(c: Clients, cfg: Config) -> str:
    found = c.ec2.describe_vpcs(Filters=_demo_filter(cfg.vpc_name))["Vpcs"]
    if found:
        vpc = found[0]["VpcId"]
    else:
        try:
            vpc = c.ec2.create_vpc(
                CidrBlock=VPC_CIDR, TagSpecifications=_tags(cfg.vpc_name, "vpc")
            )["Vpc"]["VpcId"]
        except ClientError as e:
            if _code(e) == "VpcLimitExceeded":
                raise DemoError(
                    f"VPC limit reached in {cfg.region}. Delete an unused VPC or raise the "
                    "quota (Amazon VPC: VPCs per Region), then run again."
                ) from e
            raise
        say(f"   created VPC {vpc} ({VPC_CIDR}, no internet gateway)")
    c.ec2.get_waiter("vpc_exists").wait(VpcIds=[vpc])
    c.ec2.get_waiter("vpc_available").wait(VpcIds=[vpc])
    # Private DNS on the interface endpoints needs both attributes.
    c.ec2.modify_vpc_attribute(VpcId=vpc, EnableDnsSupport={"Value": True})
    c.ec2.modify_vpc_attribute(VpcId=vpc, EnableDnsHostnames={"Value": True})
    return vpc


def _ensure_subnet(c: Clients, cfg: Config, vpc: str, az: str) -> tuple[str, str]:
    found = c.ec2.describe_subnets(
        Filters=[{"Name": "vpc-id", "Values": [vpc]}, *_demo_filter(cfg.subnet_name)]
    )["Subnets"]
    if found:
        return found[0]["SubnetId"], found[0]["AvailabilityZone"]
    subnet = _retry_eventual(
        lambda: c.ec2.create_subnet(
            VpcId=vpc,
            CidrBlock=SUBNET_CIDR,
            AvailabilityZone=az,
            TagSpecifications=_tags(cfg.subnet_name, "subnet"),
        )["Subnet"]["SubnetId"]
    )
    c.ec2.get_waiter("subnet_available").wait(SubnetIds=[subnet])
    say(f"   created subnet {subnet} ({SUBNET_CIDR} in {az}, no public IP on launch)")
    return subnet, az


def _ensure_route_table(c: Clients, cfg: Config, vpc: str, subnet: str) -> str:
    """Own route table with the local route only. The S3 gateway endpoint adds its one route."""
    found = c.ec2.describe_route_tables(
        Filters=[{"Name": "vpc-id", "Values": [vpc]}, *_demo_filter(cfg.route_table_name)]
    )["RouteTables"]
    if found:
        rt = found[0]["RouteTableId"]
        associated = {a.get("SubnetId") for a in found[0].get("Associations", [])}
    else:
        rt = c.ec2.create_route_table(
            VpcId=vpc, TagSpecifications=_tags(cfg.route_table_name, "route-table")
        )["RouteTable"]["RouteTableId"]
        associated = set()
        say(f"   created route table {rt} (local route only)")
    if subnet not in associated:
        _retry_eventual(lambda: c.ec2.associate_route_table(RouteTableId=rt, SubnetId=subnet))
    return rt


def _group_ids(c: Clients, vpc: str, name: str) -> list[str]:
    groups = c.ec2.describe_security_groups(
        Filters=[{"Name": "vpc-id", "Values": [vpc]}, {"Name": "group-name", "Values": [name]}]
    )["SecurityGroups"]
    return [g["GroupId"] for g in groups]


def _rules(c: Clients, group: str) -> list[SecurityGroupRuleTypeDef]:
    pages = c.ec2.get_paginator("describe_security_group_rules").paginate(
        Filters=[{"Name": "group-id", "Values": [group]}]
    )
    return [r for page in pages for r in page["SecurityGroupRules"]]


def _revoke_rules(c: Clients, group: str, rules: Sequence[SecurityGroupRuleTypeDef]) -> None:
    ingress = [r["SecurityGroupRuleId"] for r in rules if not r.get("IsEgress", False)]
    egress = [r["SecurityGroupRuleId"] for r in rules if r.get("IsEgress", False)]
    if ingress:
        c.ec2.revoke_security_group_ingress(GroupId=group, SecurityGroupRuleIds=ingress)
    if egress:
        c.ec2.revoke_security_group_egress(GroupId=group, SecurityGroupRuleIds=egress)


def _group(c: Clients, vpc: str, name: str, description: str) -> str:
    found = c.ec2.describe_security_groups(
        Filters=[
            {"Name": "vpc-id", "Values": [vpc]},
            {"Name": "group-name", "Values": [name]},
            *_demo_filter(),
        ]
    )["SecurityGroups"]
    if found:
        return found[0]["GroupId"]
    return c.ec2.create_security_group(
        GroupName=name,
        Description=description,
        VpcId=vpc,
        TagSpecifications=_tags(name, "security-group"),
    )["GroupId"]


def https_to(
    *, group: str | None = None, prefix_list: str | None = None
) -> list[IpPermissionTypeDef]:
    """One rule: tcp 443 to a security group or to a prefix list. Never a CIDR, never all."""
    perm: IpPermissionTypeDef = {"IpProtocol": "tcp", "FromPort": 443, "ToPort": 443}
    if group is not None:
        perm["UserIdGroupPairs"] = [{"GroupId": group}]
    if prefix_list is not None:
        perm["PrefixListIds"] = [{"PrefixListId": prefix_list}]
    return [perm]


def s3_prefix_list(c: Clients, cfg: Config) -> str:
    """The AWS-managed prefix list for S3: the addresses the gateway endpoint routes."""
    found = c.ec2.describe_managed_prefix_lists(
        Filters=[{"Name": "prefix-list-name", "Values": [f"com.amazonaws.{cfg.region}.s3"]}]
    )["PrefixLists"]
    if not found:
        raise DemoError(f"no S3 managed prefix list in {cfg.region}")
    return found[0]["PrefixListId"]


def ensure_security_groups(c: Clients, cfg: Config, vpc: str) -> SecurityGroups:
    """Instance group: no inbound rule, outbound tcp 443 to the endpoint group and to S3 only.

    Endpoint group: inbound tcp 443 from the instance group only, no outbound rule.
    Security groups do not filter DNS, NTP or instance metadata (link-local AWS services).
    """
    inst = _group(c, vpc, cfg.sg_name, "R061 demo instances: no inbound rule, outbound tcp 443")
    ep = _group(c, vpc, cfg.endpoint_sg_name, "R061 demo endpoints: tcp 443 from the instances")
    prefix_list = s3_prefix_list(c, cfg)
    _ignoring(
        lambda: _retry_eventual(
            lambda: c.ec2.authorize_security_group_ingress(
                GroupId=ep, IpPermissions=https_to(group=inst)
            )
        ),
        "InvalidPermission.Duplicate",
    )
    _ignoring(
        lambda: _retry_eventual(
            lambda: c.ec2.authorize_security_group_egress(
                GroupId=inst,
                IpPermissions=[*https_to(group=ep), *https_to(prefix_list=prefix_list)],
            )
        ),
        "InvalidPermission.Duplicate",
    )
    # Drop the allow-all egress rule every new group starts with (EC25).
    for g in (inst, ep):
        allow_all = [r for r in _rules(c, g) if r.get("IsEgress") and r.get("IpProtocol") == "-1"]
        _revoke_rules(c, g, allow_all)
    say(f"   security groups {inst} (no inbound; outbound tcp 443 to endpoints and S3) and {ep}")
    return SecurityGroups(instance=inst, endpoints=ep)


def require_no_ingress(c: Clients, group: str) -> None:
    """Refuse to launch into a group that has any inbound rule."""
    perms = c.ec2.describe_security_groups(GroupIds=[group])["SecurityGroups"][0]["IpPermissions"]
    if perms:
        raise DemoError(
            f"security group {group} has {len(perms)} inbound rule(s). The instances launch only "
            "into a group with none. Run ./teardown.sh and try again."
        )


def _owned(tags: Sequence[IamTagTypeDef]) -> bool:
    """True when the IAM resource carries demo=R061: only then may the demo reuse or delete it."""
    return any(t["Key"] == DEMO_TAG_KEY and t["Value"] == DEMO_TAG_VALUE for t in tags)


def ensure_role(c: Clients, cfg: Config) -> None:
    """Instance role with only AmazonSSMManagedInstanceCore, plus its instance profile."""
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
    except c.iam.exceptions.NoSuchEntityException:
        c.iam.create_role(
            RoleName=cfg.role_name, AssumeRolePolicyDocument=json.dumps(trust), Tags=tags
        )
        say(f"   created IAM role {cfg.role_name}")
    else:
        if not _owned(role.get("Tags", [])):
            raise DemoError(
                f"IAM role {cfg.role_name} exists and is not tagged "
                f"{DEMO_TAG_KEY}={DEMO_TAG_VALUE}, so it is not this demo's. "
                "Set namePrefix in config.yaml to another r061-* value."
            )
    c.iam.attach_role_policy(RoleName=cfg.role_name, PolicyArn=SSM_POLICY_ARN)
    try:
        prof = c.iam.get_instance_profile(InstanceProfileName=cfg.profile_name)["InstanceProfile"]
    except c.iam.exceptions.NoSuchEntityException:
        c.iam.create_instance_profile(InstanceProfileName=cfg.profile_name, Tags=tags)
        roles: list[str] = []
        say(f"   created instance profile {cfg.profile_name}")
    else:
        if not _owned(prof.get("Tags", [])):
            raise DemoError(
                f"Instance profile {cfg.profile_name} exists and is not tagged "
                f"{DEMO_TAG_KEY}={DEMO_TAG_VALUE}. Set namePrefix in config.yaml to another value."
            )
        roles = [r["RoleName"] for r in prof["Roles"]]
    if cfg.role_name not in roles:
        c.iam.add_role_to_instance_profile(
            InstanceProfileName=cfg.profile_name, RoleName=cfg.role_name
        )


def repo_endpoint_policy(bucket: str) -> str:
    """S3 gateway endpoint policy: read objects from the Amazon Linux 2023 repo bucket only."""
    return json.dumps(
        {
            "Version": "2012-10-17",
            "Statement": [
                {
                    "Effect": "Allow",
                    "Principal": "*",
                    "Action": ["s3:GetObject"],
                    "Resource": [f"arn:aws:s3:::{bucket}/*"],
                }
            ],
        }
    )


def _live_endpoint(c: Clients, name: str) -> bool:
    return bool(
        c.ec2.describe_vpc_endpoints(
            Filters=[
                *_demo_filter(name),
                {"Name": "vpc-endpoint-state", "Values": ["pending", "available"]},
            ]
        )["VpcEndpoints"]
    )


def ensure_endpoints(c: Clients, cfg: Config, net: Network, sg: str) -> None:
    """Interface endpoints for SSM (no public IP, no NAT) and an S3 gateway endpoint for dnf.

    Both live in the demo's own VPC, so their private DNS and S3 policy reach nothing else.
    The interface endpoints keep the default (full access) endpoint policy: the only callers are
    the demo's two instances, and their role allows AmazonSSMManagedInstanceCore only.
    """
    for svc in INTERFACE_ENDPOINTS:
        name = cfg.endpoint_name(svc)
        if _live_endpoint(c, name):
            continue
        ep = c.ec2.create_vpc_endpoint(
            VpcEndpointType="Interface",
            VpcId=net.vpc,
            ServiceName=f"com.amazonaws.{cfg.region}.{svc}",
            SubnetIds=[net.subnet],
            SecurityGroupIds=[sg],
            PrivateDnsEnabled=True,
            TagSpecifications=_tags(name, "vpc-endpoint"),
        )["VpcEndpoint"]
        say(f"   created VPC endpoint {ep['VpcEndpointId']} for {svc}")
    name = cfg.endpoint_name("s3")
    if not _live_endpoint(c, name):
        ep = c.ec2.create_vpc_endpoint(
            VpcEndpointType="Gateway",
            VpcId=net.vpc,
            ServiceName=f"com.amazonaws.{cfg.region}.s3",
            RouteTableIds=[net.route_table],
            PolicyDocument=repo_endpoint_policy(cfg.repo_bucket),
            TagSpecifications=_tags(name, "vpc-endpoint"),
        )["VpcEndpoint"]
        say(
            f"   created S3 gateway endpoint {ep['VpcEndpointId']} (GetObject on {cfg.repo_bucket})"
        )


def find_instances(c: Clients, cfg: Config) -> dict[str, str]:
    """Instance type -> ID of each live instance tagged demo=R061 and named for this prefix."""
    res = c.ec2.describe_instances(
        Filters=[
            *_demo_filter(*_instance_names(cfg)),
            {"Name": "instance-state-name", "Values": list(LIVE_INSTANCE_STATES)},
        ]
    )["Reservations"]
    return {str(i["InstanceType"]): i["InstanceId"] for r in res for i in r["Instances"]}


def image_ids(c: Clients, ids: Sequence[str]) -> dict[str, str]:
    """Instance ID -> the AMI it was launched from, saved with the results."""
    res = c.ec2.describe_instances(InstanceIds=list(ids))["Reservations"]
    return {i["InstanceId"]: i.get("ImageId", "unknown") for r in res for i in r["Instances"]}


def user_data(cfg: Config) -> str:
    """Dead man's switch: the instance powers off (and so terminates) after max lifetime."""
    return f"#!/bin/bash\nshutdown -h +{cfg.max_lifetime_minutes}\n"


def launch(
    c: Clients,
    cfg: Config,
    instance_type: str,
    net: Network,
    sg: str,
    ami: str,
    root_device: str,
) -> str:
    """One instance: private IP only, IMDSv2, encrypted root, terminate on OS shutdown, no key."""
    name = cfg.instance_name(instance_type)
    for attempt in range(12):
        try:
            iid = c.ec2.run_instances(
                ImageId=ami,
                InstanceType=cast("InstanceTypeType", instance_type),
                MinCount=1,
                MaxCount=1,
                IamInstanceProfile={"Name": cfg.profile_name},
                NetworkInterfaces=[
                    {
                        "DeviceIndex": 0,
                        "SubnetId": net.subnet,
                        "Groups": [sg],
                        "AssociatePublicIpAddress": False,
                    }
                ],
                BlockDeviceMappings=[
                    {
                        "DeviceName": root_device,
                        "Ebs": {
                            "Encrypted": True,
                            "DeleteOnTermination": True,
                            "VolumeType": "gp3",
                        },
                    }
                ],
                MetadataOptions={"HttpTokens": "required", "HttpEndpoint": "enabled"},
                InstanceInitiatedShutdownBehavior="terminate",
                UserData=user_data(cfg),
                TagSpecifications=_tags(name, "instance", "volume", "network-interface"),
            )["Instances"][0]["InstanceId"]
            say(f"   launched {iid} ({instance_type} in {net.az}, no public IP, encrypted root)")
            return iid
        except ClientError as e:
            code = _code(e)
            if code in CAPACITY_CODES:
                raise DemoError(
                    f"{instance_type} did not launch in {net.az}: {code}. Hard blocker: set "
                    "availabilityZone to another AZ (or a larger size) once, or stop here."
                ) from e
            # A new instance profile takes a few seconds to become usable by EC2.
            if (
                "instance profile" not in str(e).lower()
                and "iaminstanceprofile" not in str(e).lower()
            ):
                raise
            if attempt == 11:
                raise DemoError("instance profile still not usable after 2 minutes") from e
            time.sleep(10)
    raise DemoError("unreachable")


def wait_ssm_online(c: Clients, ids: Sequence[str], minutes: int = 12) -> None:
    c.ec2.get_waiter("instance_running").wait(InstanceIds=list(ids))
    deadline = time.monotonic() + minutes * 60
    while time.monotonic() < deadline:
        info = c.ssm.describe_instance_information(
            Filters=[{"Key": "InstanceIds", "Values": list(ids)}]
        )["InstanceInformationList"]
        online = {i.get("InstanceId", "") for i in info if i.get("PingStatus") == "Online"}
        if online >= set(ids):
            say(f"   SSM Agent Online on {', '.join(ids)}")
            return
        say(f"   still cooking: {len(online)}/{len(ids)} instances registered with SSM")
        time.sleep(15)
    raise DemoError(f"SSM Agent not Online after {minutes} min (check the endpoints)")


# ---------------------------------------------------------------- benchmark


def bench_commands(cfg: Config, stream_c: bytes, stream_sh: bytes) -> list[str]:
    """AWS-RunShellScript lines: write bench/ files to /opt/r061 and run stream.sh."""
    c64 = base64.b64encode(stream_c).decode()
    s64 = base64.b64encode(stream_sh).decode()
    return [
        "set -eu",
        "mkdir -p /opt/r061",
        f"echo {c64} | base64 -d > /opt/r061/stream.c",
        f"echo {s64} | base64 -d > /opt/r061/stream.sh",
        f"STREAM_ELEMENTS={cfg.stream_elements} bash /opt/r061/stream.sh",
    ]


def run_bench(c: Clients, cfg: Config, ids: Sequence[str], timeout_s: int = 900) -> dict[str, str]:
    """One SendCommand to every instance, so the runs happen in parallel. ID -> stdout."""
    commands = bench_commands(
        cfg, (BENCH_DIR / "stream.c").read_bytes(), (BENCH_DIR / "stream.sh").read_bytes()
    )
    cmd = c.ssm.send_command(
        InstanceIds=list(ids),
        DocumentName="AWS-RunShellScript",
        Parameters={"commands": commands, "executionTimeout": [str(timeout_s)]},
        TimeoutSeconds=600,
        Comment="R061 STREAM-style memory bandwidth",
    )["Command"]["CommandId"]
    say(f"   Run Command {cmd} sent to {', '.join(ids)}")
    out: dict[str, str] = {}
    deadline = time.monotonic() + timeout_s + 60
    last = 0.0
    while time.monotonic() < deadline and len(out) < len(ids):
        time.sleep(5)
        for iid in ids:
            if iid in out:
                continue
            try:
                inv = c.ssm.get_command_invocation(CommandId=cmd, InstanceId=iid)
            except c.ssm.exceptions.InvocationDoesNotExist:
                continue
            status = inv["Status"]
            if status in ("Pending", "InProgress", "Delayed"):
                continue
            text = inv.get("StandardOutputContent", "")
            if status != "Success":
                err = inv.get("StandardErrorContent", "")
                raise DemoError(f"Run Command on {iid} ended {status}:\n{text}\n{err}")
            out[iid] = text
            say(f"   {iid} finished")
        if time.monotonic() - last > 30 and len(out) < len(ids):
            say("   still cooking: gcc install, compile, 3 runs of 10 passes each")
            last = time.monotonic()
    if len(out) < len(ids):
        raise DemoError(f"Run Command {cmd} did not finish in {timeout_s} s")
    return out


# ---------------------------------------------------------------- teardown and sweep


def instance_states(c: Clients, cfg: Config) -> list[tuple[str, str, str]]:
    """(instance ID, type, state) of this prefix's instances tagged demo=R061, any state."""
    res = c.ec2.describe_instances(Filters=_demo_filter(*_instance_names(cfg)))["Reservations"]
    return [
        (i["InstanceId"], str(i["InstanceType"]), str(i["State"]["Name"]))
        for r in res
        for i in r["Instances"]
    ]


def _delete_when_free(call: Callable[[], object], what: str) -> None:
    """Delete one resource, waiting while something (an endpoint interface) still uses it."""
    for _ in range(40):
        try:
            call()
        except ClientError as e:
            code = _code(e)
            if code.endswith(".NotFound"):
                return
            if code != "DependencyViolation":
                raise
            say(f"   still cooking: {what} is still in use")
            time.sleep(15)
        else:
            say(f"   deleted {what}")
            return
    raise DemoError(f"{what} still in use; rerun ./teardown.sh")


def teardown(c: Clients, cfg: Config) -> None:
    """Delete everything tagged demo=R061 and named for this prefix, in dependency order.

    Safe to run again. Every EC2 resource is found by the demo=R061 tag plus its Name tag.
    The IAM role and profile are deleted only when they carry that tag too, so a same-named
    resource of yours is never touched.
    """
    ids = list(find_instances(c, cfg).values())
    if ids:
        say(f"   terminating {', '.join(ids)}")
        c.ec2.terminate_instances(InstanceIds=ids)
        c.ec2.get_waiter("instance_terminated").wait(InstanceIds=ids)
        say("   instances terminated")
    vols = c.ec2.describe_volumes(Filters=_demo_filter(*_instance_names(cfg)))["Volumes"]
    if vols:  # root volumes delete on termination; wait for that, delete any straggler
        for v in vols:
            if v["State"] == "available":
                c.ec2.delete_volume(VolumeId=v["VolumeId"])
        c.ec2.get_waiter("volume_deleted").wait(VolumeIds=[v["VolumeId"] for v in vols])
    _delete_endpoints(c, cfg)
    _delete_groups(c, cfg)
    _delete_network(c, cfg)
    _delete_role(c, cfg)


def _delete_endpoints(c: Clients, cfg: Config) -> None:
    mine = _demo_filter(*_endpoint_names(cfg))
    eps = c.ec2.describe_vpc_endpoints(Filters=mine)["VpcEndpoints"]
    ep_ids = [e["VpcEndpointId"] for e in eps if e["State"].lower() not in ("deleted", "deleting")]
    if ep_ids:
        say(f"   deleting VPC endpoints {', '.join(ep_ids)}")
        c.ec2.delete_vpc_endpoints(VpcEndpointIds=ep_ids)
    for _ in range(40):  # interface endpoints take a few minutes to release their interfaces
        left = [
            e["VpcEndpointId"]
            for e in c.ec2.describe_vpc_endpoints(Filters=mine)["VpcEndpoints"]
            if e["State"].lower() != "deleted"
        ]
        if not left:
            return
        say("   still cooking: VPC endpoints are deleting")
        time.sleep(15)
    raise DemoError("VPC endpoints still deleting; rerun ./teardown.sh")


def _delete_groups(c: Clients, cfg: Config) -> None:
    sgs = c.ec2.describe_security_groups(
        Filters=[
            {"Name": "group-name", "Values": [cfg.sg_name, cfg.endpoint_sg_name]},
            *_demo_filter(),
        ]
    )["SecurityGroups"]
    for sg in sgs:  # the two groups name each other in their rules: empty both first
        _revoke_rules(c, sg["GroupId"], _rules(c, sg["GroupId"]))
    for sg in sgs:
        gid = sg["GroupId"]
        _delete_when_free(partial(c.ec2.delete_security_group, GroupId=gid), gid)


def _delete_network(c: Clients, cfg: Config) -> None:
    """Route table, subnet and VPC: only the ones tagged demo=R061 and named for this prefix."""
    for vpc in c.ec2.describe_vpcs(Filters=_demo_filter(cfg.vpc_name))["Vpcs"]:
        vid = vpc["VpcId"]
        vfilter: list[FilterTypeDef] = [{"Name": "vpc-id", "Values": [vid]}, *_demo_filter()]
        for rt in c.ec2.describe_route_tables(Filters=vfilter)["RouteTables"]:
            rid = rt["RouteTableId"]
            for a in rt.get("Associations", []):
                if not a.get("Main", False) and "RouteTableAssociationId" in a:
                    c.ec2.disassociate_route_table(AssociationId=a["RouteTableAssociationId"])
            _delete_when_free(partial(c.ec2.delete_route_table, RouteTableId=rid), rid)
        for sn in c.ec2.describe_subnets(Filters=vfilter)["Subnets"]:
            sid = sn["SubnetId"]
            _delete_when_free(partial(c.ec2.delete_subnet, SubnetId=sid), sid)
        _delete_when_free(partial(c.ec2.delete_vpc, VpcId=vid), vid)


def _delete_role(c: Clients, cfg: Config) -> None:
    """Delete the demo's role and profile, each only if it carries demo=R061."""
    try:
        prof = c.iam.get_instance_profile(InstanceProfileName=cfg.profile_name)["InstanceProfile"]
    except c.iam.exceptions.NoSuchEntityException:
        pass
    else:
        if _owned(prof.get("Tags", [])):
            _ignoring(
                lambda: c.iam.remove_role_from_instance_profile(
                    InstanceProfileName=cfg.profile_name, RoleName=cfg.role_name
                ),
                "NoSuchEntity",
            )
            _ignoring(
                lambda: c.iam.delete_instance_profile(InstanceProfileName=cfg.profile_name),
                "NoSuchEntity",
            )
        else:
            say(f"   kept instance profile {cfg.profile_name}: not tagged demo=R061")
    try:
        role = c.iam.get_role(RoleName=cfg.role_name)["Role"]
    except c.iam.exceptions.NoSuchEntityException:
        pass
    else:
        if _owned(role.get("Tags", [])):
            _ignoring(
                lambda: c.iam.detach_role_policy(RoleName=cfg.role_name, PolicyArn=SSM_POLICY_ARN),
                "NoSuchEntity",
            )
            _ignoring(lambda: c.iam.delete_role(RoleName=cfg.role_name), "NoSuchEntity")
        else:
            say(f"   kept IAM role {cfg.role_name}: not tagged demo=R061")
    say(f"   IAM role {cfg.role_name} and instance profile {cfg.profile_name} removed if present")


def _collect(c: Clients, cfg: Config) -> list[tuple[str, list[str]]]:
    """(kind, ids) for every resource type the demo can leave behind. Read-only."""
    names = [cfg.sg_name, cfg.endpoint_sg_name]
    eps = c.ec2.describe_vpc_endpoints(Filters=_demo_filter(*_endpoint_names(cfg)))["VpcEndpoints"]
    enis = c.ec2.describe_network_interfaces(Filters=_demo_filter(*_instance_names(cfg)))[
        "NetworkInterfaces"
    ]
    enis += c.ec2.describe_network_interfaces(Filters=[{"Name": "group-name", "Values": names}])[
        "NetworkInterfaces"
    ]
    keys = c.ec2.describe_key_pairs(
        Filters=[{"Name": "key-name", "Values": [f"{cfg.name_prefix}*"]}]
    )
    iam_left: list[str] = []
    try:
        if _owned(c.iam.get_role(RoleName=cfg.role_name)["Role"].get("Tags", [])):
            iam_left.append("role")
    except ClientError as e:
        if _code(e) != "NoSuchEntity":
            raise
    try:
        prof = c.iam.get_instance_profile(InstanceProfileName=cfg.profile_name)["InstanceProfile"]
        if _owned(prof.get("Tags", [])):
            iam_left.append("instance-profile")
    except ClientError as e:
        if _code(e) != "NoSuchEntity":
            raise
    return [
        (
            "instances (live)",
            [i for i, _, s in instance_states(c, cfg) if s not in ("terminated", "shutting-down")],
        ),
        (
            "volumes",
            [
                v["VolumeId"]
                for v in c.ec2.describe_volumes(Filters=_demo_filter(*_instance_names(cfg)))[
                    "Volumes"
                ]
            ],
        ),
        ("vpc endpoints", [e["VpcEndpointId"] for e in eps if e["State"].lower() != "deleted"]),
        (
            "security groups",
            [
                g["GroupId"]
                for g in c.ec2.describe_security_groups(
                    Filters=[{"Name": "group-name", "Values": names}, *_demo_filter()]
                )["SecurityGroups"]
            ],
        ),
        ("network interfaces", sorted({n["NetworkInterfaceId"] for n in enis})),
        (
            "route tables",
            [
                r["RouteTableId"]
                for r in c.ec2.describe_route_tables(Filters=_demo_filter(cfg.route_table_name))[
                    "RouteTables"
                ]
            ],
        ),
        (
            "subnets",
            [
                s["SubnetId"]
                for s in c.ec2.describe_subnets(Filters=_demo_filter(cfg.subnet_name))["Subnets"]
            ],
        ),
        (
            "vpcs",
            [v["VpcId"] for v in c.ec2.describe_vpcs(Filters=_demo_filter(cfg.vpc_name))["Vpcs"]],
        ),
        ("key pairs", [k.get("KeyName", "?") for k in keys["KeyPairs"]]),
        ("iam", iam_left),
    ]


def leftovers(c: Clients, cfg: Config) -> list[str]:
    """One 'kind: id' line per resource the demo still has in the Region. Prints nothing."""
    return [f"{kind}: {i}" for kind, items in _collect(c, cfg) for i in items]


def sweep(c: Clients, cfg: Config) -> list[str]:
    """One line per resource type; returns the leftovers (empty list = clean)."""
    left: list[str] = []
    for kind, items in _collect(c, cfg):
        say(f"   {kind:<20}{', '.join(items) if items else 'none'}")
        left.extend(f"{kind}: {i}" for i in items)
    return left


def latest_ami(c: Clients) -> str:
    return c.ssm.get_parameter(Name=AMI_PARAMETER)["Parameter"]["Value"]


def root_device(c: Clients, ami: str) -> str:
    """The AMI's root device name (/dev/xvda on Amazon Linux 2023), read rather than assumed."""
    return str(c.ec2.describe_images(ImageIds=[ami])["Images"][0]["RootDeviceName"])
