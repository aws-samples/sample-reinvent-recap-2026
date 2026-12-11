# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
from __future__ import annotations

from typing import TYPE_CHECKING

import boto3
import pytest
from botocore.stub import ANY, Stubber

from r106 import aws
from r106.blocks import GIB, SnapshotSize, VolumeRow, decide, render_table
from r106.config import Config, ConfigError, Trim
from r106.scripts import finish_script, nvme_device, stage_script

if TYPE_CHECKING:
    from mypy_boto3_ec2.type_defs import IpPermissionOutputTypeDef

KIB512 = 512 * 1024
PER_GIB = GIB // KIB512  # 2048 blocks of 512 KiB


def _row(name: str, state: str, snap2_blocks: int) -> VolumeRow:
    s1 = SnapshotSize("snap-1", 2 * PER_GIB, KIB512)
    return VolumeRow(name, "vol-x", state, state, s1, SnapshotSize("snap-2", snap2_blocks, KIB512))


def test_trim_snapshot_far_smaller_passes() -> None:
    rows = [_row("r106-notrim", "disabled", 2 * PER_GIB + 30), _row("r106-trim", "enabled", 30)]
    v = decide(rows, data_gib=2)
    assert v.passed, v.reasons
    assert "left out" in v.reasons[0]


def test_both_snapshots_big_fails() -> None:
    rows = [_row("r106-notrim", "disabled", 2 * PER_GIB), _row("r106-trim", "enabled", 2 * PER_GIB)]
    v = decide(rows, data_gib=2)
    assert not v.passed
    assert "not far fewer" in v.reasons[0]


def test_trim_state_must_differ() -> None:
    rows = [_row("a", "disabled", 10), _row("b", "disabled", 10)]
    assert not decide(rows, data_gib=2).passed
    assert not decide([], data_gib=2).passed


def test_plain_volume_must_still_hold_data() -> None:
    rows = [_row("r106-notrim", "disabled", 100), _row("r106-trim", "enabled", 0)]
    v = decide(rows, data_gib=2)
    assert not v.passed
    assert "expected about 2 GiB" in v.reasons[0]


def test_table_shows_gib() -> None:
    out = render_table([_row("r106-trim", "enabled", PER_GIB // 2)])
    assert "r106-trim" in out
    assert "0.50 GiB" in out
    assert "2.00 GiB" in out


def test_config_rejects_bad_values() -> None:
    with pytest.raises(ConfigError):
        Config(name_prefix="prod")
    with pytest.raises(ConfigError):
        Config(volume_size_gib=8, data_gib=8)
    with pytest.raises(ConfigError):
        Config(region="us-west-2", availability_zone="us-east-1a")


def test_names() -> None:
    cfg = Config()
    assert cfg.volume_name(Trim.ENABLED) == "r106-trim"
    assert cfg.snapshot_name(Trim.DISABLED, 2) == "r106-notrim-snap2"


def test_scripts() -> None:
    mounts = {"notrim": "vol-0abc", "trim": "vol-0def"}
    assert nvme_device("vol-0abc").endswith("Amazon_Elastic_Block_Store_vol0abc")
    stage = "\n".join(stage_script(mounts, data_gib=2))
    assert "mkfs.xfs -q -f -K" in stage
    assert "count=512" in stage  # 2 GiB in 4 MiB blocks
    assert "lsblk --discard" in stage
    assert 'echo "kernel: $(uname -r)"' in stage
    lines = finish_script(mounts, frozenset({"trim"}))
    finish = "\n".join(lines)
    assert lines[0] == "set -eu"
    assert "rm -f /mnt/trim/data.bin" in finish
    assert finish.index("umount /mnt/trim") < finish.index("fstrim -v /mnt/trim")
    assert "umount /mnt/trim" in lines  # its own command, so set -e stops on a failed umount
    # fstrim on the no-TRIM volume fails on purpose; the script must keep going.
    assert "fstrim -v /mnt/notrim 2>&1 || true" in lines
    # On the TRIM volume a failed fstrim must fail the Run Command.
    assert "fstrim -v /mnt/trim 2>&1" in lines
    assert "fstrim -v /mnt/trim 2>&1 || true" not in lines
    assert not any("|| true" in line for line in lines if "notrim" not in line)


def _clients() -> aws.Clients:
    s = boto3.Session(region_name="us-west-2", aws_access_key_id="x", aws_secret_access_key="x")
    return aws.Clients(s.client("ec2"), s.client("ebs"), s.client("ssm"), s.client("iam"))


def test_count_blocks_follows_next_token() -> None:
    c = _clients()
    page = [{"BlockIndex": i, "BlockToken": f"t{i}"} for i in range(3)]
    with Stubber(c.ebs) as st:
        st.add_response(
            "list_snapshot_blocks",
            {"Blocks": page, "BlockSize": KIB512, "NextToken": "n1"},
            {"SnapshotId": "snap-1", "MaxResults": 10000},
        )
        st.add_response(
            "list_snapshot_blocks",
            {"Blocks": page[:2], "BlockSize": KIB512},
            {"SnapshotId": "snap-1", "MaxResults": 10000, "NextToken": "n1"},
        )
        size = aws.count_blocks(c, "snap-1")
    assert size.blocks == 5
    assert size.block_size == KIB512


def test_trim_state_reads_attachment() -> None:
    assert aws.trim_state({"Attachments": [{"TrimState": "enabled"}]}) == "enabled"
    assert aws.trim_state({"Attachments": []}) == "(not attached)"


SG = "sg-0abc1234"
OPEN_EGRESS: list[IpPermissionOutputTypeDef] = [
    {"IpProtocol": "-1", "IpRanges": [{"CidrIp": "0.0.0.0/0"}]}
]
HTTPS_SELF: IpPermissionOutputTypeDef = {
    "IpProtocol": "tcp",
    "FromPort": 443,
    "ToPort": 443,
    "UserIdGroupPairs": [{"GroupId": SG}],
}
OPEN_HTTPS: IpPermissionOutputTypeDef = {**HTTPS_SELF, "IpRanges": [{"CidrIp": "0.0.0.0/0"}]}
WRONG_PORT: IpPermissionOutputTypeDef = {**HTTPS_SELF, "ToPort": 8443}
OTHER_GROUP: IpPermissionOutputTypeDef = {
    **HTTPS_SELF,
    "UserIdGroupPairs": [{"GroupId": "sg-0other000"}],
}


def test_egress_is_narrowed_only_for_https_to_own_group() -> None:
    assert aws.egress_is_narrowed([HTTPS_SELF], SG)
    assert not aws.egress_is_narrowed(OPEN_EGRESS, SG)
    assert not aws.egress_is_narrowed([], SG)
    assert not aws.egress_is_narrowed([HTTPS_SELF, *OPEN_EGRESS], SG)
    assert not aws.egress_is_narrowed([OPEN_HTTPS], SG)
    assert not aws.egress_is_narrowed([WRONG_PORT], SG)
    assert not aws.egress_is_narrowed([OTHER_GROUP], SG)


def test_restrict_egress_replaces_allow_all_with_https_to_self() -> None:
    c = _clients()
    with Stubber(c.ec2) as st:
        st.add_response(
            "describe_security_groups",
            {"SecurityGroups": [{"GroupId": SG, "IpPermissionsEgress": OPEN_EGRESS}]},
            {"GroupIds": [SG]},
        )
        st.add_response(
            "revoke_security_group_egress", {}, {"GroupId": SG, "IpPermissions": OPEN_EGRESS}
        )
        st.add_response(
            "authorize_security_group_egress", {}, {"GroupId": SG, "IpPermissions": [HTTPS_SELF]}
        )
        aws.restrict_egress(c, SG)
        st.assert_no_pending_responses()


def test_restrict_egress_leaves_a_narrowed_group_alone() -> None:
    c = _clients()
    with Stubber(c.ec2) as st:
        st.add_response(
            "describe_security_groups",
            {"SecurityGroups": [{"GroupId": SG, "IpPermissionsEgress": [HTTPS_SELF]}]},
            {"GroupIds": [SG]},
        )
        aws.restrict_egress(c, SG)
        st.assert_no_pending_responses()


def test_data_volumes_are_created_encrypted() -> None:
    c = _clients()
    with Stubber(c.ec2) as st:
        for _ in Trim:  # find_volumes: nothing exists yet
            st.add_response("describe_volumes", {"Volumes": []}, {"Filters": ANY})
        for trim in Trim:
            st.add_response(
                "create_volume",
                {"VolumeId": f"vol-0{trim.value[:3]}00000"},
                {
                    "AvailabilityZone": "us-west-2a",
                    "Size": 8,
                    "VolumeType": "gp3",
                    "Encrypted": True,
                    "TrimOnAttach": trim.value,
                    "TagSpecifications": ANY,
                },
            )
        st.add_response(
            "describe_volumes",
            {"Volumes": [{"State": "available"}, {"State": "available"}]},
            {"VolumeIds": ANY},
        )
        ids = aws.create_volumes(c, Config())
        st.assert_no_pending_responses()
    assert set(ids) == set(Trim)


def test_instance_root_volume_is_encrypted_and_has_no_public_ip() -> None:
    c = _clients()
    with Stubber(c.ec2) as ec2, Stubber(c.ssm) as ssm:
        ssm.add_response(
            "get_parameter",
            {"Parameter": {"Value": "ami-0123456789abcdef0"}},
            {"Name": ANY},
        )
        ec2.add_response("describe_instances", {"Reservations": []}, {"Filters": ANY})
        ec2.add_response(
            "describe_images",
            {
                "Images": [
                    {
                        "RootDeviceName": "/dev/xvda",
                        "ImageOwnerAlias": "amazon",
                        "Name": "al2023-ami-2023.9-kernel-6.18-arm64",
                    }
                ]
            },
            {"ImageIds": ["ami-0123456789abcdef0"]},
        )
        ec2.add_response(
            "run_instances",
            {"Instances": [{"InstanceId": "i-0abc12345"}]},
            {
                "ImageId": "ami-0123456789abcdef0",
                "InstanceType": "t4g.micro",
                "MinCount": 1,
                "MaxCount": 1,
                "IamInstanceProfile": {"Name": "r106-ssm-profile"},
                "NetworkInterfaces": [
                    {
                        "DeviceIndex": 0,
                        "SubnetId": "subnet-0abc",
                        "Groups": [SG],
                        "AssociatePublicIpAddress": False,
                    }
                ],
                "MetadataOptions": {"HttpTokens": "required", "HttpEndpoint": "enabled"},
                "BlockDeviceMappings": [
                    {
                        "DeviceName": "/dev/xvda",
                        "Ebs": {"Encrypted": True, "DeleteOnTermination": True},
                    }
                ],
                "TagSpecifications": ANY,
            },
        )
        assert aws.ensure_instance(c, Config(), "subnet-0abc", SG) == "i-0abc12345"
        ec2.assert_no_pending_responses()


def test_instance_refuses_an_ami_not_owned_by_amazon() -> None:
    c = _clients()
    with Stubber(c.ec2) as ec2, Stubber(c.ssm) as ssm:
        ssm.add_response("get_parameter", {"Parameter": {"Value": "ami-0bad"}}, {"Name": ANY})
        ec2.add_response("describe_instances", {"Reservations": []}, {"Filters": ANY})
        ec2.add_response(
            "describe_images",
            {"Images": [{"RootDeviceName": "/dev/xvda", "OwnerId": "123456789012"}]},
            {"ImageIds": ["ami-0bad"]},
        )
        with pytest.raises(aws.DemoError, match="not owned by Amazon"):
            aws.ensure_instance(c, Config(), "subnet-0abc", SG)
        ec2.assert_no_pending_responses()


DEMO_TAGS = [{"Key": "demo", "Value": "R106"}, {"Key": "Name", "Value": "r106-sg"}]


def test_has_demo_tag() -> None:
    assert aws.has_demo_tag(DEMO_TAGS)
    assert not aws.has_demo_tag([{"Key": "demo", "Value": "R104"}])
    assert not aws.has_demo_tag([])


def test_owned_filter_needs_tag_and_name_prefix() -> None:
    f = aws._owned_filter(Config(name_prefix="r106-b"))
    assert {"Name": "tag:demo", "Values": ["R106"]} in f
    assert {"Name": "tag:Name", "Values": ["r106-b-*"]} in f


def test_untagged_same_name_security_group_is_not_adopted() -> None:
    c = _clients()
    with Stubber(c.ec2) as st:
        st.add_response(
            "describe_security_groups",
            {"SecurityGroups": [{"GroupId": SG, "GroupName": "r106-sg", "Tags": []}]},
            {"Filters": ANY},
        )
        with pytest.raises(aws.DemoError, match="without tag demo=R106"):
            aws.ensure_security_group(c, Config(), "vpc-0abc")
        st.assert_no_pending_responses()


def test_adopted_group_gets_its_ingress_back() -> None:
    c = _clients()
    with Stubber(c.ec2) as st:
        st.add_response(
            "describe_security_groups",
            {"SecurityGroups": [{"GroupId": SG, "Tags": DEMO_TAGS, "IpPermissions": []}]},
            {"Filters": ANY},
        )
        st.add_response(
            "authorize_security_group_ingress", {}, {"GroupId": SG, "IpPermissions": [HTTPS_SELF]}
        )
        st.add_response(
            "describe_security_groups",
            {"SecurityGroups": [{"GroupId": SG, "IpPermissionsEgress": [HTTPS_SELF]}]},
            {"GroupIds": [SG]},
        )
        assert aws.ensure_security_group(c, Config(), "vpc-0abc") == SG
        st.assert_no_pending_responses()


def test_untagged_same_name_role_is_not_adopted() -> None:
    c = _clients()
    with Stubber(c.iam) as st:
        st.add_response(
            "get_role",
            {
                "Role": {
                    "Path": "/",
                    "RoleName": "r106-ssm-role",
                    "RoleId": "AROAEXAMPLEEXAMPLE01",
                    "Arn": "arn:aws:iam::123456789012:role/r106-ssm-role",
                    "CreateDate": "2026-12-01T00:00:00Z",
                    "Tags": [],
                }
            },
            {"RoleName": "r106-ssm-role"},
        )
        with pytest.raises(aws.DemoError, match="without tag demo=R106"):
            aws.ensure_role(c, Config())
        st.assert_no_pending_responses()


def _eni(eni_id: str, group: str) -> dict[str, object]:
    return {"NetworkInterfaceId": eni_id, "Groups": [{"GroupName": group, "GroupId": "sg-0x"}]}


def test_other_workloads_lists_only_foreign_network_interfaces() -> None:
    c = _clients()
    with Stubber(c.ec2) as st:
        st.add_response(
            "describe_network_interfaces",
            {"NetworkInterfaces": [_eni("eni-0mine", "r106-sg"), _eni("eni-0other", "app-sg")]},
            {"Filters": [{"Name": "vpc-id", "Values": ["vpc-0abc"]}]},
        )
        assert aws.other_workloads(c, Config(), "vpc-0abc") == ["eni-0other"]


def test_infra_stops_before_creating_anything_in_a_busy_vpc() -> None:
    c = _clients()
    with Stubber(c.ec2) as st:
        st.add_response("describe_vpcs", {"Vpcs": [{"VpcId": "vpc-0abc"}]}, {"Filters": ANY})
        st.add_response(
            "describe_subnets", {"Subnets": [{"SubnetId": "subnet-0abc"}]}, {"Filters": ANY}
        )
        st.add_response(
            "describe_network_interfaces",
            {"NetworkInterfaces": [_eni("eni-0other", "app-sg")]},
            {"Filters": ANY},
        )
        with pytest.raises(aws.DemoError, match="Nothing was created"):
            aws.ensure_infra(c, Config())
        st.assert_no_pending_responses()


ROLE = {
    "Path": "/",
    "RoleName": "r106-ssm-role",
    "RoleId": "AROAEXAMPLEEXAMPLE01",
    "Arn": "arn:aws:iam::123456789012:role/r106-ssm-role",
    "CreateDate": "2026-12-01T00:00:00Z",
}
PROFILE = {
    "Path": "/",
    "InstanceProfileName": "r106-ssm-profile",
    "InstanceProfileId": "AIPAEXAMPLEEXAMPLE01",
    "Arn": "arn:aws:iam::123456789012:instance-profile/r106-ssm-profile",
    "CreateDate": "2026-12-01T00:00:00Z",
    "Roles": [ROLE],
}


def test_delete_role_detaches_every_policy_of_a_tagged_role() -> None:
    c = _clients()
    tags = [{"Key": "demo", "Value": "R106"}]
    extra = "arn:aws:iam::123456789012:policy/extra"
    with Stubber(c.iam) as st:
        st.add_response(
            "get_instance_profile",
            {"InstanceProfile": {**PROFILE, "Tags": tags}},
            {"InstanceProfileName": "r106-ssm-profile"},
        )
        st.add_response(
            "remove_role_from_instance_profile",
            {},
            {"InstanceProfileName": "r106-ssm-profile", "RoleName": "r106-ssm-role"},
        )
        st.add_response("delete_instance_profile", {}, {"InstanceProfileName": "r106-ssm-profile"})
        st.add_response("get_role", {"Role": {**ROLE, "Tags": tags}}, {"RoleName": "r106-ssm-role"})
        st.add_response(
            "list_attached_role_policies",
            {
                "AttachedPolicies": [
                    {"PolicyArn": "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"},
                    {"PolicyArn": extra},
                ]
            },
            {"RoleName": "r106-ssm-role"},
        )
        st.add_response(
            "list_role_policies", {"PolicyNames": ["inline1"]}, {"RoleName": "r106-ssm-role"}
        )
        st.add_response("detach_role_policy", {}, {"RoleName": "r106-ssm-role", "PolicyArn": ANY})
        st.add_response("detach_role_policy", {}, {"RoleName": "r106-ssm-role", "PolicyArn": extra})
        st.add_response(
            "delete_role_policy", {}, {"RoleName": "r106-ssm-role", "PolicyName": "inline1"}
        )
        st.add_response("delete_role", {}, {"RoleName": "r106-ssm-role"})
        aws._delete_role(c, Config())
        st.assert_no_pending_responses()


def test_delete_role_keeps_an_untagged_role_and_profile() -> None:
    c = _clients()
    with Stubber(c.iam) as st:
        st.add_response(
            "get_instance_profile",
            {"InstanceProfile": {**PROFILE, "Tags": []}},
            {"InstanceProfileName": "r106-ssm-profile"},
        )
        st.add_response("get_role", {"Role": {**ROLE, "Tags": []}}, {"RoleName": "r106-ssm-role"})
        aws._delete_role(c, Config())
        st.assert_no_pending_responses()
