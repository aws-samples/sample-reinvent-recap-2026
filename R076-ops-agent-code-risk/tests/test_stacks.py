# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Synthesize both stacks offline and prove the PR patches change what the brief says."""

from __future__ import annotations

import importlib.util
import json
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Protocol, cast

import aws_cdk as cdk
import pytest
from agent_space import AgentSpaceStack
from aws_cdk.assertions import Annotations, Match, Template
from cdk_nag import AwsSolutionsChecks
from constructs import Construct
from sample_app.stack import PotionShopStack

DEMO = Path(__file__).resolve().parent.parent
ENV = cdk.Environment(region="us-west-2")  # account stays a token, so no account ID appears


class StackFactory(Protocol):
    def __call__(
        self, scope: Construct, cid: str, *, prefix: str, env: cdk.Environment | None = None
    ) -> cdk.Stack: ...


def _potion_template(stack_cls: StackFactory) -> Template:
    return Template.from_stack(stack_cls(cdk.App(), "t", prefix="r076", env=ENV))


def _wildcard_statements(t: Template) -> list[object]:
    found: list[object] = []
    for pol in t.find_resources("AWS::IAM::Policy").values():
        for st in pol["Properties"]["PolicyDocument"]["Statement"]:
            if st.get("Resource") == "*":
                found.append(st)
    return found


def test_agent_space_stack() -> None:
    t = Template.from_stack(AgentSpaceStack(cdk.App(), "s", space_name="r076-space", env=ENV))
    t.has_resource_properties("AWS::DevOpsAgent::AgentSpace", {"Name": "r076-space"})
    t.has_resource_properties(
        "AWS::DevOpsAgent::Association",
        {
            "ServiceId": "aws",
            "Configuration": {"Aws": Match.object_like({"AccountType": "monitor"})},
        },
    )
    roles = t.find_resources("AWS::IAM::Role")
    assert {r["Properties"]["RoleName"] for r in roles.values()} == {
        "r076-space-agent-role",
        "r076-space-operator-role",
    }
    # Every trust statement is scoped to this account (confused-deputy guard).
    for r in roles.values():
        for st in r["Properties"]["AssumeRolePolicyDocument"]["Statement"]:
            assert st["Condition"]["StringEquals"]["aws:SourceAccount"] == {"Ref": "AWS::AccountId"}


def test_baseline_app_is_least_privilege_with_alarm() -> None:
    t = _potion_template(PotionShopStack)
    t.resource_count_is("AWS::CloudWatch::Alarm", 1)
    t.resource_count_is("AWS::DynamoDB::Table", 1)
    assert _wildcard_statements(t) == []
    assert "FunctionUrl" not in json.dumps(t.to_json())


def _load_patched(tmp_path: Path, patches: list[str]) -> StackFactory:
    work = tmp_path / "repo"
    shutil.copytree(DEMO / "sample-app", work)
    for p in patches:
        subprocess.run(["git", "apply", str(DEMO / "pr-changes" / p)], cwd=work, check=True)
    name = f"patched_{'_'.join(x.split('.')[0] for x in patches)}"
    spec = importlib.util.spec_from_file_location(name, work / "sample_app" / "stack.py")
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return cast(StackFactory, mod.PotionShopStack)


def test_risky_patch_adds_wildcard_and_drops_alarm(tmp_path: Path) -> None:
    t = _potion_template(_load_patched(tmp_path, ["risky.patch"]))
    t.resource_count_is("AWS::CloudWatch::Alarm", 0)
    assert any(
        st == {"Action": "dynamodb:*", "Effect": "Allow", "Resource": "*"}
        for st in _wildcard_statements(t)
    )


def test_fixed_patch_restores_baseline(tmp_path: Path) -> None:
    t = _potion_template(_load_patched(tmp_path, ["risky.patch", "fixed.patch"]))
    t.resource_count_is("AWS::CloudWatch::Alarm", 1)
    assert _wildcard_statements(t) == []


@pytest.mark.parametrize("which", ["agent-space", "sample-app"])
def test_cdk_nag_aws_solutions_has_no_unsuppressed_findings(which: str) -> None:
    app = cdk.App()
    stack: cdk.Stack = (
        AgentSpaceStack(app, "s", space_name="r076-space", env=ENV)
        if which == "agent-space"
        else PotionShopStack(app, "t", prefix="r076", env=ENV)
    )
    cdk.Aspects.of(stack).add(AwsSolutionsChecks())
    annotations = Annotations.from_stack(stack)
    pattern = Match.string_like_regexp("AwsSolutions-.*")
    assert annotations.find_error("*", pattern) == []
    assert annotations.find_warning("*", pattern) == []
