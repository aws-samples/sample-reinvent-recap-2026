# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Every AWS Assurance call the demo makes, in one place. Names follow botocore 1.44.20."""

import time
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from typing import Final

from botocore.exceptions import ClientError
from mypy_boto3_assurance import AssuranceClient
from mypy_boto3_assurance.type_defs import AssessmentFilterTypeDef

from r094.config import DemoConfig
from r094.findings import Finding, Priority, RequirementResult, Snapshot
from r094.framework import CONTROLS, GROUP_ID, GROUP_TITLE, Control

TERMINAL: Final[frozenset[str]] = frozenset(
    {"FINISHED", "NEEDS_ATTENTION", "NOT_APPLICABLE", "ERROR", "USER_ERROR"}
)
FAILED: Final[frozenset[str]] = frozenset({"ERROR", "USER_ERROR"})
POLL_SECONDS: Final[float] = 30.0
OWNER_TAG: Final[tuple[str, str]] = ("r094-demo", "assurance")


class DemoError(RuntimeError):
    """A step that cannot continue. The message says what to do next."""


def error_code(err: ClientError) -> str:
    return str(err.response.get("Error", {}).get("Code", ""))


def ignore(code: str, call: Callable[[], object]) -> bool:
    """Run `call`; swallow only the named error code. Returns False when it was swallowed."""
    try:
        call()
    except ClientError as err:
        if error_code(err) != code:
            raise
        return False
    return True


def same_resource(expected: str, identifier: str) -> bool:
    """True when `identifier` is `expected` or an ARN ending in `:expected` or `/expected`."""
    return identifier == expected or identifier.endswith((f":{expected}", f"/{expected}"))


@dataclass(frozen=True, slots=True)
class AssessmentRow:
    assessment_id: str
    control_id: str
    status: str
    trigger: str


@dataclass(frozen=True, slots=True)
class Assurance:
    """Thin wrapper over the client. `sleep` and `clock` are injectable so tests never wait."""

    client: AssuranceClient
    cfg: DemoConfig
    say: Callable[[str], None] = print
    sleep: Callable[[float], None] = time.sleep
    clock: Callable[[], float] = time.monotonic
    poll_seconds: float = POLL_SECONDS

    # Environment -------------------------------------------------------------------------------

    def find_environment(self) -> str | None:
        """ARN of the environment named in config.yaml, or None."""
        for page in self.client.get_paginator("list_environments").paginate():
            for env in page["environments"]:
                if env["environmentName"] == self.cfg.environment_name:
                    return env["environmentArn"]
        return None

    def require_owned(self, env_arn: str) -> None:
        """Refuse an environment this demo did not create (it carries no r094-demo tag)."""
        tags = self.client.list_tags_for_resource(resourceArn=env_arn)["tags"]
        if not any((t.get("key"), t.get("value")) == OWNER_TAG for t in tags):
            raise DemoError(
                f"environment {self.cfg.environment_name} has no {'='.join(OWNER_TAG)} tag, "
                "so this demo did not create it. Set a different environment_name in config.yaml."
            )

    def ensure_environment(self) -> str:
        """Create a single-account environment that scans only the configured Region."""
        arn = self.find_environment()
        if arn:
            self.require_owned(arn)
            self.say(f"environment {self.cfg.environment_name} exists")
            return arn
        arn = self.client.create_environment(
            environmentName=self.cfg.environment_name,
            description="R094 demo: sample resources with compliance gaps",
            environmentScope="SINGLE_ACCOUNT",
            regions=[self.cfg.region],
            tags=[{"key": "r094-demo", "value": "assurance"}],
        )["environmentArn"]
        self.say(
            f"environment {self.cfg.environment_name} created "
            f"(scope: this account, {self.cfg.region} only)"
        )
        return arn

    def evidence_location(self, env_arn: str) -> str:
        env = self.client.get_environment(lookup={"environmentArn": env_arn})["environment"]
        return env.get("evidenceLocation", "")

    # Framework ---------------------------------------------------------------------------------

    def framework_status(self, env_arn: str) -> str | None:
        """PENDING, ACTIVE or None when the custom framework version does not exist."""
        pages = self.client.get_paginator("list_frameworks").paginate(
            environmentArn=env_arn, type="CUSTOM"
        )
        for page in pages:
            for fw in page["frameworks"]:
                if (
                    fw.get("framework") == self.cfg.framework
                    and fw.get("frameworkVersion") == self.cfg.framework_version
                ):
                    return fw.get("status", "PENDING")
        return None

    def ensure_framework(self, env_arn: str) -> None:
        """Create, fill and publish the three-control custom framework (once)."""
        status = self.framework_status(env_arn)
        name, version = self.cfg.framework, self.cfg.framework_version
        if status == "ACTIVE":
            self.say(f"framework {name} {version} already published")
            return
        if status is None:
            self.client.create_framework(
                environmentArn=env_arn,
                framework=name,
                frameworkVersion=version,
                title=GROUP_TITLE,
                description="Three automated-scan controls for the R094 sample resources.",
            )
        # A rerun after a half-finished setup finds these already there (ConflictException).
        ignore(
            "ConflictException",
            lambda: self.client.create_control_group(
                environmentArn=env_arn,
                framework=name,
                frameworkVersion=version,
                controlId=GROUP_ID,
                title=GROUP_TITLE,
                displayOrder=1,
            ),
        )
        for control in CONTROLS:
            if not ignore("ConflictException", self._create_control(env_arn, control)):
                self._require_same_control(env_arn, control)
        self.client.publish_framework(
            environmentArn=env_arn, framework=name, frameworkVersion=version
        )
        self.say(f"framework {name} {version} published ({len(CONTROLS)} automated-scan controls)")

    def _create_control(self, env_arn: str, c: Control) -> Callable[[], object]:
        def call() -> object:
            return self.client.create_control(
                environmentArn=env_arn,
                framework=self.cfg.framework,
                frameworkVersion=self.cfg.framework_version,
                controlId=c.control_id,
                parentControlId=GROUP_ID,
                title=c.title,
                description=c.description,
                requirements=[{"id": c.requirement_id, "description": c.requirement}],
                controlIntents=[c.intent],
                workflowType="automated-scan",
                displayOrder=c.order,
            )

        return call

    def _require_same_control(self, env_arn: str, c: Control) -> None:
        """A leftover control from an edited earlier run must match, or the results lie."""
        got = self.client.get_control(
            environmentArn=env_arn,
            framework=self.cfg.framework,
            frameworkVersion=self.cfg.framework_version,
            controlId=c.control_id,
        )["control"]
        want_requirements = [(c.requirement_id, c.requirement)]
        got_requirements = [(r["id"], r["description"]) for r in got.get("requirements", [])]
        if (
            got.get("title") != c.title
            or got.get("description") != c.description
            or got_requirements != want_requirements
            or got.get("controlIntents", []) != [c.intent]
        ):
            raise DemoError(
                f"control {c.control_id} already exists in framework {self.cfg.framework} "
                f"{self.cfg.framework_version} with different text. Run ./teardown.sh, or set a "
                "new framework_version in config.yaml."
            )

    # Project, discovery, enablement ------------------------------------------------------------

    def ensure_project(self, env_arn: str) -> None:
        """Create the project. CreateProject returns success without changes if it exists."""
        self.client.create_project(
            environmentArn=env_arn,
            project=self.cfg.project,
            resourceFilters=[self.cfg.project_filter],
        )
        self.say(f"project {self.cfg.project}, scope: {self.cfg.project_filter}")

    def discovered(self, env_arn: str) -> tuple[tuple[str, ...], str]:
        """Resource identifiers in the project's scope, and the inventory coverage."""
        ids: list[str] = []
        coverage = "COMPLETE"
        pages = self.client.get_paginator("list_discovered_resources").paginate(
            environmentArn=env_arn, project=self.cfg.project
        )
        for page in pages:
            ids += [r["resourceIdentifier"] for r in page["resourceIdentifiers"]]
            page_coverage = page.get("coverage", "COMPLETE")
            if page_coverage != "COMPLETE":  # one partial page makes the whole listing partial
                coverage = page_coverage
        return tuple(ids), coverage

    def wait_discovery(self, env_arn: str, expected: Sequence[str]) -> tuple[str, ...]:
        """Poll until every expected identifier is in the project. Discovery itself bills no APU."""
        deadline = self.clock() + self.cfg.discovery_wait_minutes * 60
        while True:
            ids, coverage = self.discovered(env_arn)
            missing = [e for e in expected if not any(same_resource(e, i) for i in ids)]
            if not missing and coverage == "COMPLETE":
                self.say(f"discovered {len(ids)} resource(s) in the project:")
                for i in ids:
                    self.say(f"    {i}")
                return ids
            if self.clock() >= deadline:
                what = ", ".join(missing) if missing else f"(coverage {coverage})"
                raise DemoError(
                    f"after {self.cfg.discovery_wait_minutes} min the project still misses {what}. "
                    "The first discovery can take up to an hour; run the same command again later."
                )
            self.say(
                f"still cooking: {len(ids)} resource(s) found, coverage {coverage}, "
                f"waiting for {len(missing)} more"
            )
            self.sleep(self.poll_seconds)

    def ensure_enabled(self, env_arn: str) -> None:
        """Enable the framework in the project, assessed daily (SCHEDULED, the default)."""
        enabled = self.client.list_enabled_frameworks(
            environmentArn=env_arn, project=self.cfg.project
        )["enabledFrameworks"]
        if any(
            e.get("framework") == self.cfg.framework
            and e.get("frameworkVersion") == self.cfg.framework_version
            for e in enabled
        ):
            self.say("framework already enabled in the project")
            return
        self.client.enable_framework(
            environmentArn=env_arn,
            framework=self.cfg.framework,
            frameworkVersion=self.cfg.framework_version,
            project=self.cfg.project,
            assessmentMode="SCHEDULED",
        )
        self.say(f"framework enabled in project {self.cfg.project}")

    # Assessments -------------------------------------------------------------------------------

    def assessment_rows(
        self, env_arn: str, assessment_id: str | None = None
    ) -> list[AssessmentRow]:
        """Assessment summaries for our framework in the project."""
        filters: list[AssessmentFilterTypeDef] = [
            {"name": "framework", "values": [self.cfg.framework]}
        ]
        if assessment_id:
            filters.append({"name": "assessment-id", "values": [assessment_id]})
        rows: list[AssessmentRow] = []
        pages = self.client.get_paginator("list_assessments").paginate(
            environmentArn=env_arn, project=self.cfg.project, filters=filters
        )
        for page in pages:
            rows += [
                AssessmentRow(
                    assessment_id=a["assessmentId"],
                    control_id=a["controlId"],
                    status=a.get("status", ""),
                    trigger=a.get("trigger", ""),
                )
                for a in page["assessments"]
            ]
        return rows

    def _find_started(self, env_arn: str, attempts: int = 12, pause: float = 10.0) -> str:
        """Id of an in-progress assessment for our framework, polled for up to two minutes."""
        for _ in range(attempts):
            running = [r for r in self.assessment_rows(env_arn) if r.status == "IN_PROGRESS"]
            if running:
                return running[0].assessment_id
            self.sleep(pause)
        raise DemoError("StartAssessment returned no assessmentId and none appeared in progress")

    def run_assessment(self, env_arn: str) -> str:
        """Start one framework-level assessment, or join one already running, and wait for it.

        Joining avoids paying twice if enabling the framework already started an assessment.
        """
        running = [r for r in self.assessment_rows(env_arn) if r.status == "IN_PROGRESS"]
        if running:
            assessment_id = running[0].assessment_id
            self.say(
                f"joining assessment {assessment_id}, already in progress "
                f"(trigger {running[0].trigger or 'unknown'})"
            )
        else:
            assessment_id = self.client.start_assessment(
                environmentArn=env_arn,
                framework=self.cfg.framework,
                frameworkVersion=self.cfg.framework_version,
                project=self.cfg.project,
            ).get("assessmentId", "")
            if not assessment_id:
                # A framework-level start returned no id in us-west-2 on 2026-12-08;
                # find the run it started through ListAssessments instead.
                assessment_id = self._find_started(env_arn)
            self.say(f"assessment {assessment_id} started")
        deadline = self.clock() + self.cfg.assessment_wait_minutes * 60
        while True:
            rows = self.assessment_rows(env_arn, assessment_id)
            statuses = sorted({r.status for r in rows})
            if rows and all(s in TERMINAL for s in statuses):
                if all(r.status in FAILED for r in rows):
                    raise DemoError(f"assessment {assessment_id} ended with {', '.join(statuses)}")
                self.say(f"assessment {assessment_id} done: {', '.join(statuses)}")
                return assessment_id
            if self.clock() >= deadline:
                raise DemoError(
                    f"assessment {assessment_id} still {statuses or 'not listed'} after "
                    f"{self.cfg.assessment_wait_minutes} min; rerun to keep waiting (it joins it)"
                )
            self.say(f"still cooking: assessment {', '.join(statuses) or 'not listed yet'}")
            self.sleep(self.poll_seconds)

    def snapshot(self, env_arn: str, assessment_id: str, label: str) -> Snapshot:
        """Tasks (findings with remediation text) and per-requirement results."""
        findings: list[Finding] = []
        pages = self.client.get_paginator("list_tasks").paginate(
            environmentArn=env_arn,
            project=self.cfg.project,
            filters=[{"name": "framework", "values": [self.cfg.framework]}],
        )
        for page in pages:
            for t in page["tasks"]:
                task = self.client.get_task(
                    environmentArn=env_arn,
                    project=self.cfg.project,
                    framework=t["framework"],
                    frameworkVersion=t["frameworkVersion"],
                    controlId=t["controlId"],
                    taskId=t["taskId"],
                )["task"]
                findings.append(
                    Finding(
                        task_id=task["taskId"],
                        control_id=task["controlId"],
                        title=task["title"],
                        status=task["status"],
                        priority=Priority(task.get("priority", "NONE")),
                        description=task.get("description", ""),
                    )
                )
        requirements: list[RequirementResult] = []
        for c in CONTROLS:
            st = self.client.get_control_status(
                environmentArn=env_arn,
                project=self.cfg.project,
                framework=self.cfg.framework,
                frameworkVersion=self.cfg.framework_version,
                controlId=c.control_id,
            )
            requirements += [
                RequirementResult(
                    control_id=c.control_id,
                    requirement_id=r["requirementId"],
                    status=r["status"],
                    control_status=st["status"],
                    rationale=r.get("rationale", ""),
                )
                for r in st["requirementStatuses"]
            ]
        return Snapshot(
            label=label,
            assessment_id=assessment_id,
            findings=tuple(findings),
            requirements=tuple(requirements),
        )

    # Teardown ----------------------------------------------------------------------------------

    def teardown(self) -> None:
        """Disable and delete the framework, then the project, then the environment. Idempotent."""
        env_arn = self.find_environment()
        if env_arn is None:
            self.say(f"environment {self.cfg.environment_name}: not found, nothing to delete")
            return
        self.require_owned(env_arn)
        name, version, project = self.cfg.framework, self.cfg.framework_version, self.cfg.project
        nf = "ResourceNotFoundException"
        ignore(
            nf,
            lambda: self.client.disable_framework(
                environmentArn=env_arn, framework=name, frameworkVersion=version, project=project
            ),
        )
        self.say("framework disabled in the project (this deletes its assessments and tasks)")
        self._retry_conflict(
            lambda: ignore(
                nf,
                lambda: self.client.delete_framework(
                    environmentArn=env_arn, framework=name, frameworkVersion=version
                ),
            )
        )
        self.say("custom framework deleted")
        ignore(nf, lambda: self.client.delete_project(environmentArn=env_arn, project=project))
        self.say(f"project {project} deleted")
        self._retry_conflict(
            lambda: ignore(nf, lambda: self.client.delete_environment(environmentArn=env_arn))
        )
        self.say(f"environment {self.cfg.environment_name} deleted (background cleanup follows)")

    def _retry_conflict(self, call: Callable[[], object], attempts: int = 20) -> None:
        """Deletes can conflict while the previous delete finishes in the background."""
        for attempt in range(1, attempts + 1):
            if ignore("ConflictException", call):
                return
            if attempt == attempts:
                raise DemoError("still ConflictException after retries; run ./teardown.sh again")
            self.say("still cooking: waiting for the previous delete to finish")
            self.sleep(self.poll_seconds / 2)
