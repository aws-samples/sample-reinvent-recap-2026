// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//! Shared by the test files: the contract, a fake inner shell, and a scripted agent.

#![allow(dead_code, reason = "each test file uses a different part")]

use std::path::Path;
use std::sync::{Arc, Mutex};

use futures::stream;
use serde_json::Value;
use strands::Agent;
use strands::sandbox::{
    ExecuteOptions, ExecutionResult, ExecutionStream, ExecutionStreamItem, PosixShellSandbox,
    Sandbox,
};
use strands::testing::{MockModel, MockTurn};
use strands::types::{ContentBlock, ToolResultContent, ToolUseBlock};

use r168::agent::build_agent;
use r168::container_shell::ContainerShell;

/// The work directory the fake shell pretends to have. Nothing is created there.
pub const WORK: &str = "/r168-test/out/work";

/// `../tests/contract.json`, the rules all three agents follow.
pub fn contract() -> Value {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../tests/contract.json");
    let text = std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("{}: {e}", path.display()));
    serde_json::from_str(&text).unwrap_or_else(|e| panic!("contract.json: {e}"))
}

/// The strings in a contract list.
pub fn strings(value: &Value) -> Vec<String> {
    value
        .as_array()
        .map(|a| {
            a.iter()
                .filter_map(|v| v.as_str().map(str::to_owned))
                .collect()
        })
        .unwrap_or_default()
}

/// An inner shell with no Docker: records every command and answers `aGVsbG8K` ("hello\n" in
/// base64), so a file read through the SDK's defaults succeeds.
#[derive(Debug, Clone, Default)]
pub struct FakeShell {
    pub seen: Arc<Mutex<Vec<String>>>,
}

impl FakeShell {
    pub fn commands(&self) -> Vec<String> {
        self.seen.lock().map(|s| s.clone()).unwrap_or_default()
    }
}

impl PosixShellSandbox for FakeShell {
    fn execute_streaming(&self, command: &str, _options: ExecuteOptions) -> ExecutionStream {
        if let Ok(mut seen) = self.seen.lock() {
            seen.push(command.to_owned());
        }
        let result = ExecutionResult::new(0, "aGVsbG8K\n", "");
        Box::pin(stream::iter([Ok(ExecutionStreamItem::from(result))]))
    }
}

/// The fence around a fake shell, and the fake, to read what reached it.
pub fn fenced() -> (Arc<ContainerShell<FakeShell>>, FakeShell) {
    let fake = FakeShell::default();
    (
        Arc::new(ContainerShell::new(fake.clone(), Path::new(WORK))),
        fake,
    )
}

/// A tool call as one scripted model turn.
pub fn tool_turn(id: &str, name: &str, input: Value) -> MockTurn {
    MockTurn::content([ContentBlock::ToolUse(ToolUseBlock::new(name, id, input))])
}

/// The agent with a scripted model and the fenced fake shell.
pub async fn scripted_agent(turns: Vec<MockTurn>, shell: Arc<ContainerShell<FakeShell>>) -> Agent {
    let model = MockModel::from_turns(turns);
    build_agent(model, shell as Arc<dyn Sandbox>, None)
        .await
        .unwrap_or_else(|e| panic!("build_agent: {e}"))
}

/// The text of the tool result for `id`.
pub fn tool_result(agent: &Agent, id: &str) -> String {
    let mut text = String::new();
    for message in agent.messages() {
        for block in &message.content {
            if let ContentBlock::ToolResult(r) = block
                && r.tool_use_id == id
            {
                for c in &r.content {
                    match c {
                        ToolResultContent::Text(t) => text.push_str(&t.text),
                        ToolResultContent::Json(j) => text.push_str(&j.json.to_string()),
                        other => text.push_str(&format!("{other:?}")),
                    }
                }
            }
        }
    }
    text
}
