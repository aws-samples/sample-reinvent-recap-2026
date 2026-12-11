# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
from __future__ import annotations

import base64
import json
from dataclasses import replace
from datetime import UTC, datetime

import boto3
import pytest
from botocore.stub import ANY, Stubber

from r061 import aws
from r061.cli import main, plan_text
from r061.compare import Kernel, ParseError, from_json, parse, pct, render_table, to_json
from r061.config import SSM_POLICY_ARN, Config, ConfigError

SAMPLE = """\
INFO arch aarch64
INFO nproc 1
INFO cpu Neoverse-V2
INFO run 1
Copy 20000.0
Scale 19000.0
Add 21000.0
Triad 21500.0
INFO run 2
Copy 20500.0
Scale 19100.0
Add 21100.0
Triad 21000.0
INFO run 3
Copy 19900.0
Scale 19200.0
Add 21200.0
Triad 22000.0
"""


def test_parse_takes_median_per_kernel() -> None:
    r = parse(SAMPLE, "x8g.medium", "i-old", 1)
    assert r.cpu == "Neoverse-V2"
    assert r.rate(Kernel.COPY) == 20000.0
    assert r.rate(Kernel.TRIAD) == 21500.0
    assert r.mbps == (20000.0, 19100.0, 21100.0, 21500.0)


def test_parse_needs_three_runs() -> None:
    with pytest.raises(ParseError, match="expected 3 Triad"):
        parse(SAMPLE.replace("Triad 22000.0\n", ""), "x8g.medium", "i-old", 1)
    with pytest.raises(ParseError, match="bad rate"):
        parse(SAMPLE.replace("Copy 20000.0", "Copy fast"), "x8g.medium", "i-old", 1)


def test_table_has_triad_and_percent() -> None:
    old = parse(SAMPLE, "x8g.medium", "i-old", 1)
    faster = (
        SAMPLE.replace("Triad 21500.0", "Triad 26875.0")
        .replace("Triad 21000.0", "Triad 26000.0")
        .replace("Triad 22000.0", "Triad 27000.0")
    )
    new = parse(faster, "x9g.medium", "i-new", 1)
    out = render_table(new, old, "us-west-2")
    triad = next(line for line in out.splitlines() if line.startswith("Triad"))
    assert "26,875" in triad
    assert "21,500" in triad
    assert triad.rstrip().endswith("+25.0%")
    assert "us-west-2" in out
    assert "1 vCPU" in out


def test_pct_and_json_round_trip() -> None:
    assert pct(90.0, 100.0) == pytest.approx(-10.0)
    with pytest.raises(ParseError):
        pct(1.0, 0.0)
    old = parse(SAMPLE, "x8g.medium", "i-old", 1)
    new = parse(SAMPLE, "x9g.medium", "i-new", 1)
    assert from_json(to_json(new, old, "us-west-2")) == (new, old, "us-west-2")
    with pytest.raises(ParseError):
        from_json(json.dumps({"new": {}, "old": {}, "region": "x"}))


def test_config_rejects_bad_values() -> None:
    with pytest.raises(ConfigError):
        Config(region="eu-west-1")
    with pytest.raises(ConfigError):
        Config(name_prefix="prod")
    with pytest.raises(ConfigError):
        Config(new_type="x9g.medium", old_type="x9g.medium")
    with pytest.raises(ConfigError):
        Config(availability_zone="us-east-1a")
    with pytest.raises(ConfigError):
        Config(stream_elements=1000)
    assert Config().instance_name("x9g.medium") == "r061-x9g-medium"
    assert Config(region="us-east-1").repo_bucket == "al2023-repos-us-east-1-de612dc2"


def test_plan_is_offline_and_complete() -> None:
    text = plan_text(Config())
    for needle in (
        "x9g.medium",
        "x8g.medium",
        "no public IP",
        "dedicated VPC r061-vpc",
        "no internet gateway",
        "your default VPC is not touched",
        "no inbound rule and outbound tcp 443 only",
        "encrypted root volume",
        "teardown",
        "USD 0.25 per hour",
    ):
        assert needle in text


def test_common_azs() -> None:
    offers = {
        "x9g.medium": ["us-west-2b", "us-west-2a"],
        "x8g.medium": ["us-west-2a", "us-west-2c"],
    }
    assert aws.common_azs(offers, ["x9g.medium", "x8g.medium"]) == ["us-west-2a"]
    assert aws.common_azs({"x9g.medium": ["us-west-2b"]}, ["x9g.medium", "x8g.medium"]) == []


def test_endpoint_policy_is_read_only_on_repo_bucket() -> None:
    doc = json.loads(aws.repo_endpoint_policy("al2023-repos-us-west-2-de612dc2"))
    (st,) = doc["Statement"]
    assert st["Action"] == ["s3:GetObject"]
    assert st["Resource"] == ["arn:aws:s3:::al2023-repos-us-west-2-de612dc2/*"]


def test_bench_commands_carry_both_files() -> None:
    lines = aws.bench_commands(Config(), b"int main(){}", b"echo hi")
    joined = "\n".join(lines)
    assert base64.b64encode(b"int main(){}").decode() in joined
    assert lines[-1] == "STREAM_ELEMENTS=100000000 bash /opt/r061/stream.sh"
    assert "shutdown -h +60" in aws.user_data(Config())


def _clients() -> aws.Clients:
    s = boto3.Session(region_name="us-west-2", aws_access_key_id="x", aws_secret_access_key="x")
    return aws.Clients(s.client("ec2"), s.client("ssm"), s.client("iam"))


def test_offered_azs_reads_offerings() -> None:
    c = _clients()
    with Stubber(c.ec2) as st:
        st.add_response(
            "describe_instance_type_offerings",
            {
                "InstanceTypeOfferings": [
                    {
                        "InstanceType": "x9g.medium",
                        "LocationType": "availability-zone",
                        "Location": "us-west-2b",
                    },
                    {
                        "InstanceType": "x8g.medium",
                        "LocationType": "availability-zone",
                        "Location": "us-west-2b",
                    },
                    {
                        "InstanceType": "x8g.medium",
                        "LocationType": "availability-zone",
                        "Location": "us-west-2a",
                    },
                ]
            },
            {
                "LocationType": "availability-zone",
                "Filters": [{"Name": "instance-type", "Values": ["x9g.medium", "x8g.medium"]}],
            },
        )
        assert aws.offered_azs(c, Config()) == ["us-west-2b"]


def test_capacity_error_is_a_hard_blocker() -> None:
    c = _clients()
    net = aws.Network("vpc-1", "subnet-1", "rtb-1", "us-west-2a")
    with Stubber(c.ec2) as st:
        st.add_client_error("run_instances", "InsufficientInstanceCapacity", "none left")
        with pytest.raises(aws.DemoError, match="Hard blocker"):
            aws.launch(c, Config(), "x9g.medium", net, "sg-1", "ami-1", "/dev/xvda")


# ---------------------------------------------------------------- dedicated VPC, groups, teardown


def test_choose_az() -> None:
    assert aws.choose_az(Config(), ["us-west-2a", "us-west-2b"]) == "us-west-2a"
    assert aws.choose_az(Config(availability_zone="us-west-2b"), ["us-west-2a", "us-west-2b"]) == (
        "us-west-2b"
    )
    with pytest.raises(aws.DemoError):
        aws.choose_az(Config(availability_zone="us-west-2c"), ["us-west-2a"])
    with pytest.raises(aws.DemoError):
        aws.choose_az(Config(), [])


def test_https_rules_are_443_to_a_group_or_prefix_list_only() -> None:
    (to_group,) = aws.https_to(group="sg-ep")
    assert to_group == {
        "IpProtocol": "tcp",
        "FromPort": 443,
        "ToPort": 443,
        "UserIdGroupPairs": [{"GroupId": "sg-ep"}],
    }
    (to_s3,) = aws.https_to(prefix_list="pl-s3")
    assert to_s3["PrefixListIds"] == [{"PrefixListId": "pl-s3"}]
    assert "IpRanges" not in to_group
    assert "IpRanges" not in to_s3


def test_security_groups_have_no_inbound_and_egress_443_only() -> None:
    c = _clients()
    perm_group = {
        "IpProtocol": "tcp",
        "FromPort": 443,
        "ToPort": 443,
        "UserIdGroupPairs": [{"GroupId": "sg-inst"}],
    }
    with Stubber(c.ec2) as st:
        st.add_response("describe_security_groups", {"SecurityGroups": []})
        st.add_response("create_security_group", {"GroupId": "sg-inst"})
        st.add_response("describe_security_groups", {"SecurityGroups": []})
        st.add_response("create_security_group", {"GroupId": "sg-ep"})
        st.add_response(
            "describe_managed_prefix_lists", {"PrefixLists": [{"PrefixListId": "pl-s3"}]}
        )
        st.add_response(
            "authorize_security_group_ingress",
            {},
            {"GroupId": "sg-ep", "IpPermissions": [perm_group]},
        )
        st.add_response(
            "authorize_security_group_egress",
            {},
            {
                "GroupId": "sg-inst",
                "IpPermissions": [
                    {
                        "IpProtocol": "tcp",
                        "FromPort": 443,
                        "ToPort": 443,
                        "UserIdGroupPairs": [{"GroupId": "sg-ep"}],
                    },
                    {
                        "IpProtocol": "tcp",
                        "FromPort": 443,
                        "ToPort": 443,
                        "PrefixListIds": [{"PrefixListId": "pl-s3"}],
                    },
                ],
            },
        )
        st.add_response(
            "describe_security_group_rules",
            {
                "SecurityGroupRules": [
                    {"SecurityGroupRuleId": "sgr-allow-all", "IsEgress": True, "IpProtocol": "-1"},
                    {"SecurityGroupRuleId": "sgr-443", "IsEgress": True, "IpProtocol": "tcp"},
                ]
            },
        )
        st.add_response(
            "revoke_security_group_egress",
            {},
            {"GroupId": "sg-inst", "SecurityGroupRuleIds": ["sgr-allow-all"]},
        )
        st.add_response(
            "describe_security_group_rules",
            {
                "SecurityGroupRules": [
                    {"SecurityGroupRuleId": "sgr-ep-all", "IsEgress": True, "IpProtocol": "-1"},
                    {"SecurityGroupRuleId": "sgr-ep-in", "IsEgress": False, "IpProtocol": "tcp"},
                ]
            },
        )
        st.add_response(
            "revoke_security_group_egress",
            {},
            {"GroupId": "sg-ep", "SecurityGroupRuleIds": ["sgr-ep-all"]},
        )
        got = aws.ensure_security_groups(c, Config(), "vpc-1")
        st.assert_no_pending_responses()
    assert got == aws.SecurityGroups(instance="sg-inst", endpoints="sg-ep")


def test_launch_refuses_a_group_with_inbound_rules() -> None:
    c = _clients()
    with Stubber(c.ec2) as st:
        st.add_response(
            "describe_security_groups",
            {
                "SecurityGroups": [
                    {
                        "GroupId": "sg-1",
                        "IpPermissions": [{"IpProtocol": "tcp", "FromPort": 22, "ToPort": 22}],
                    }
                ]
            },
            {"GroupIds": ["sg-1"]},
        )
        with pytest.raises(aws.DemoError, match="1 inbound rule"):
            aws.require_no_ingress(c, "sg-1")
    with Stubber(c.ec2) as st:
        st.add_response(
            "describe_security_groups",
            {"SecurityGroups": [{"GroupId": "sg-2", "IpPermissions": []}]},
            {"GroupIds": ["sg-2"]},
        )
        aws.require_no_ingress(c, "sg-2")


def test_launch_sets_encrypted_root_imdsv2_private_ip_and_terminate() -> None:
    c = _clients()
    net = aws.Network("vpc-1", "subnet-1", "rtb-1", "us-west-2a")
    expected = {
        "ImageId": "ami-1",
        "InstanceType": "x9g.medium",
        "MinCount": 1,
        "MaxCount": 1,
        "IamInstanceProfile": {"Name": "r061-ssm-profile"},
        "NetworkInterfaces": [
            {
                "DeviceIndex": 0,
                "SubnetId": "subnet-1",
                "Groups": ["sg-1"],
                "AssociatePublicIpAddress": False,
            }
        ],
        "BlockDeviceMappings": [
            {
                "DeviceName": "/dev/xvda",
                "Ebs": {"Encrypted": True, "DeleteOnTermination": True, "VolumeType": "gp3"},
            }
        ],
        "MetadataOptions": {"HttpTokens": "required", "HttpEndpoint": "enabled"},
        "InstanceInitiatedShutdownBehavior": "terminate",
        "UserData": ANY,
        "TagSpecifications": ANY,
    }
    with Stubber(c.ec2) as st:
        st.add_response("run_instances", {"Instances": [{"InstanceId": "i-1"}]}, expected)
        assert aws.launch(c, Config(), "x9g.medium", net, "sg-1", "ami-1", "/dev/xvda") == "i-1"


def test_teardown_empties_both_groups_before_deleting_either() -> None:
    c = _clients()
    with Stubber(c.ec2) as st:
        st.add_response(
            "describe_security_groups",
            {"SecurityGroups": [{"GroupId": "sg-inst"}, {"GroupId": "sg-ep"}]},
        )
        st.add_response(
            "describe_security_group_rules",
            {"SecurityGroupRules": [{"SecurityGroupRuleId": "sgr-1", "IsEgress": True}]},
        )
        st.add_response(
            "revoke_security_group_egress",
            {},
            {"GroupId": "sg-inst", "SecurityGroupRuleIds": ["sgr-1"]},
        )
        st.add_response(
            "describe_security_group_rules",
            {"SecurityGroupRules": [{"SecurityGroupRuleId": "sgr-2", "IsEgress": False}]},
        )
        st.add_response(
            "revoke_security_group_ingress",
            {},
            {"GroupId": "sg-ep", "SecurityGroupRuleIds": ["sgr-2"]},
        )
        st.add_response("delete_security_group", {}, {"GroupId": "sg-inst"})
        st.add_response("delete_security_group", {}, {"GroupId": "sg-ep"})
        aws._delete_groups(c, Config())
        st.assert_no_pending_responses()


def _role(tags: list[dict[str, str]]) -> dict[str, object]:
    return {
        "Role": {
            "Path": "/",
            "RoleName": "r061-ssm-role",
            "RoleId": "AROAEXAMPLEEXAMPLE1",
            "Arn": "arn:aws:iam::aws:role/r061-ssm-role",
            "CreateDate": datetime(2026, 12, 1, tzinfo=UTC),
            "Tags": tags,
        }
    }


def test_a_same_named_role_without_the_demo_tag_is_not_reused() -> None:
    c = _clients()
    with Stubber(c.iam) as st:
        st.add_response("get_role", _role([]), {"RoleName": "r061-ssm-role"})
        with pytest.raises(aws.DemoError, match="not tagged demo=R061"):
            aws.ensure_role(c, Config())


def test_teardown_never_deletes_an_untagged_role_or_profile() -> None:
    c = _clients()
    with Stubber(c.iam) as st:
        st.add_response(
            "get_instance_profile",
            {
                "InstanceProfile": {
                    "Path": "/",
                    "InstanceProfileName": "r061-ssm-profile",
                    "InstanceProfileId": "AIPAEXAMPLEEXAMPLE1",
                    "Arn": "arn:aws:iam::aws:instance-profile/r061-ssm-profile",
                    "CreateDate": datetime(2026, 12, 1, tzinfo=UTC),
                    "Roles": [],
                    "Tags": [],
                }
            },
            {"InstanceProfileName": "r061-ssm-profile"},
        )
        st.add_response("get_role", _role([]), {"RoleName": "r061-ssm-role"})
        aws._delete_role(c, Config())  # a delete call here would fail: none is queued
        st.assert_no_pending_responses()


def test_teardown_deletes_a_tagged_role() -> None:
    c = _clients()
    with Stubber(c.iam) as st:
        st.add_client_error("get_instance_profile", "NoSuchEntity")
        st.add_response(
            "get_role", _role([{"Key": "demo", "Value": "R061"}]), {"RoleName": "r061-ssm-role"}
        )
        st.add_response(
            "detach_role_policy",
            {},
            {"RoleName": "r061-ssm-role", "PolicyArn": SSM_POLICY_ARN},
        )
        st.add_response("delete_role", {}, {"RoleName": "r061-ssm-role"})
        aws._delete_role(c, Config())
        st.assert_no_pending_responses()


@pytest.mark.parametrize(
    "args",
    [
        ["--prefix", "r061;id"],
        ["--new-type", "x9g.medium;id"],
        ["--region", "eu-west-1"],
        ["--max-lifetime", "5"],
        ["--elements", "1000"],
    ],
)
def test_shell_metacharacters_and_out_of_range_values_are_rejected(args: list[str]) -> None:
    assert main(["plan", *args]) == 1


@pytest.mark.parametrize(
    "args", [["--max-lifetime", "64;id"], ["--elements", "$(id)"], ["--elements", "1e8;rm"]]
)
def test_non_numeric_values_are_rejected_by_the_parser(args: list[str]) -> None:
    with pytest.raises(SystemExit) as e:
        main(["plan", *args])
    assert e.value.code == 2


def test_instances_and_endpoints_are_matched_by_tag_and_this_prefix_names() -> None:
    c = _clients()
    cfg = Config(name_prefix="r061-b")
    with Stubber(c.ec2) as st:
        st.add_response(
            "describe_instances",
            {"Reservations": []},
            {
                "Filters": [
                    {"Name": "tag:demo", "Values": ["R061"]},
                    {"Name": "tag:Name", "Values": ["r061-b-x9g-medium", "r061-b-x8g-medium"]},
                    {"Name": "instance-state-name", "Values": ANY},
                ]
            },
        )
        endpoints = {
            "Filters": [
                {"Name": "tag:demo", "Values": ["R061"]},
                {
                    "Name": "tag:Name",
                    "Values": [
                        "r061-b-ssm",
                        "r061-b-ssmmessages",
                        "r061-b-ec2messages",
                        "r061-b-s3",
                    ],
                },
            ]
        }
        st.add_response("describe_vpc_endpoints", {"VpcEndpoints": []}, endpoints)
        st.add_response("describe_vpc_endpoints", {"VpcEndpoints": []}, endpoints)
        assert aws.find_instances(c, cfg) == {}
        aws._delete_endpoints(c, cfg)
        st.assert_no_pending_responses()


def test_results_record_gcc_and_ami() -> None:
    old = parse(SAMPLE + "INFO gcc 11.5.0\n", "x8g.medium", "i-old", 1)
    assert old.gcc == "11.5.0"
    new = parse(SAMPLE, "x9g.medium", "i-new", 1)
    assert new.gcc == "unknown"
    old = replace(old, ami="ami-0abc")
    assert from_json(to_json(new, old, "us-west-2")) == (new, old, "us-west-2")
    assert "AMI unknown / ami-0abc" in render_table(new, old, "us-west-2")
