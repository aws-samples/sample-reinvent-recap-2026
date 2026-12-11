# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""CDK app. Stack names come from context so the shell scripts and the app agree on one prefix."""

from __future__ import annotations

from aws_cdk import App, Tags
from stacks import BaselineProps, BaselineStack, DataProps, DataStack, base_rpu, require, split_ids


def context(app: App, key: str, default: str) -> str:
    value = app.node.try_get_context(key)
    return default if value is None else str(value)


def main() -> None:
    app = App()
    prefix = context(app, "prefix", "r036")
    DataStack(
        app,
        f"{prefix}-data",
        DataProps(
            glue_database=context(app, "glue_database", f"{prefix}_express_db"),
            glue_table=context(app, "glue_table", "contracts"),
            data_prefix="contracts",
        ),
    )
    if context(app, "with_baseline", "false") == "true":
        subnets = split_ids(context(app, "subnet_ids", ""))
        groups = split_ids(context(app, "security_group_ids", ""))
        require(subnets, "subnet_ids")
        require(groups, "security_group_ids")
        BaselineStack(
            app,
            f"{prefix}-baseline",
            BaselineProps(
                namespace=f"{prefix}-classic-ns",
                workgroup=f"{prefix}-classic-wg",
                base_rpu=base_rpu(context(app, "base_rpu", "4")),
                admin_username=f"{prefix}admin",
                subnet_ids=subnets,
                security_group_ids=groups,
            ),
        )
    Tags.of(app).add("demo", prefix)
    app.synth()


if __name__ == "__main__":
    main()
