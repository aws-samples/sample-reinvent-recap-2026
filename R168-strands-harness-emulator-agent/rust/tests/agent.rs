// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//! The fence, the guard hook and the command line, with a scripted model and a fake shell. No
//! Docker, no model call, no AWS call.

mod common;

use std::process::Command;

use serde_json::json;
use strands::sandbox::Sandbox;
use strands::testing::MockTurn;

use common::{WORK, fenced, scripted_agent, tool_result, tool_turn};

#[tokio::test]
async fn read_write_and_edit_are_refused_outside_the_work_dir() {
    let (shell, fake) = fenced();
    let inside = format!("{WORK}/report.md");
    let mut agent = scripted_agent(
        vec![
            tool_turn("t1", "read", json!({"path": "/etc/passwd"})),
            tool_turn(
                "t2",
                "write",
                json!({"path": "/tmp/outside.txt", "content": "x"}),
            ),
            tool_turn(
                "t3",
                "edit",
                json!({"path": "/tmp/outside.txt", "old_str": "a", "new_str": "b"}),
            ),
            tool_turn("t4", "read", json!({"path": inside})),
            MockTurn::text("Done."),
        ],
        shell,
    )
    .await;
    agent
        .invoke("Try the fence.")
        .await
        .unwrap_or_else(|e| panic!("{e}"));
    let refusal = format!("outside the work directory {WORK}");
    for id in ["t1", "t2", "t3"] {
        let result = tool_result(&agent, id);
        assert!(result.contains(&refusal), "{id}: {result}");
    }
    assert!(tool_result(&agent, "t4").contains("hello"));
    let seen = fake.commands();
    assert!(
        seen.iter()
            .all(|c| !c.contains("/etc/passwd") && !c.contains("/tmp/outside"))
    );
    assert!(seen.iter().any(|c| c.contains(&inside)), "{seen:?}");
}

#[tokio::test]
async fn list_and_remove_are_fenced_too() {
    let (shell, fake) = fenced();
    assert!(shell.list_files("/etc").await.is_err());
    assert!(shell.remove_file(&format!("{WORK}/../x")).await.is_err());
    assert!(fake.commands().is_empty());
    assert!(
        shell
            .remove_file(&format!("{WORK}/a/../b.txt"))
            .await
            .is_ok()
    );
    assert!(
        fake.commands()
            .iter()
            .any(|c| c.contains(&format!("{WORK}/b.txt")))
    );
}

#[tokio::test]
async fn the_guard_cancels_a_profile_before_the_sandbox_sees_it() {
    let (shell, fake) = fenced();
    let mut agent = scripted_agent(
        vec![
            tool_turn(
                "t1",
                "shell",
                json!({"command": "aws s3 ls --profile default"}),
            ),
            tool_turn(
                "t2",
                "shell",
                json!({"command": "aws sts get-caller-identity"}),
            ),
            MockTurn::text("Done."),
        ],
        shell,
    )
    .await;
    agent
        .invoke("Escape.")
        .await
        .unwrap_or_else(|e| panic!("{e}"));
    assert!(
        tool_result(&agent, "t1").contains(
            "Blocked by the demo's safety hook: this command uses an AWS profile (the shell must \
             only use the Emulator). Use the AWS CLI as configured, in the current directory."
        ),
        "{}",
        tool_result(&agent, "t1")
    );
    let seen = fake.commands();
    assert!(seen.iter().all(|c| !c.contains("--profile")), "{seen:?}");
    // The control: an allowed command does reach the sandbox.
    assert!(
        seen.iter()
            .any(|c| c.contains("aws sts get-caller-identity")),
        "{seen:?}"
    );
}

fn run_agent(args: &[&str]) -> (Option<i32>, String) {
    let out = Command::new(env!("CARGO_BIN_EXE_r168-agent"))
        .args(args)
        .env_remove("AWS_ENDPOINT_URL")
        .output()
        .unwrap_or_else(|e| panic!("{e}"));
    (
        out.status.code(),
        String::from_utf8_lossy(&out.stderr).into_owned(),
    )
}

#[test]
fn a_bad_run_id_exits_2() {
    let (code, stderr) = run_agent(&["--run-id", "Bad-Id"]);
    assert_eq!(code, Some(2));
    assert_eq!(
        stderr,
        "ERROR: --run-id must be 1 to 32 lowercase letters or digits.\n"
    );
}

#[test]
fn a_non_bedrock_model_exits_2() {
    let (code, stderr) = run_agent(&["--run-id", "abc123", "--model", "openai/gpt-5"]);
    assert_eq!(code, Some(2));
    assert!(
        stderr.starts_with("ERROR: --model must be a Bedrock model"),
        "{stderr}"
    );
}
