// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//! R168 in Rust: a Strands harness agent that builds AWS resources, safely, on AWS Emulator.
//!
//! The model runs on Amazon Bedrock with your normal AWS credentials. The agent's shell and file
//! tools run inside a Docker container that sees only the work directory and gets the Emulator's
//! settings, so `aws s3api create-bucket` lands in the Emulator, not in your account.
//!
//! The Python agent (`../agent.py`) is the reference; every value here matches
//! `../tests/contract.json`, and the tests check that.

// The shell container, the file modes and `id` are POSIX. Windows users run the demo in WSL.
#[cfg(not(unix))]
compile_error!("this demo's Emulator shell wrapper is for macOS and Linux (use WSL on Windows).");

pub mod agent;
pub mod container;
pub mod container_shell;
pub mod guard;

use strands_harness::BuiltinToolName;

/// The model, unless `--model` or `R168_MODEL` says otherwise.
pub const DEFAULT_MODEL: &str = "bedrock/global.anthropic.claude-sonnet-5-5";
/// The Emulator port, unless `--port` or `EMULATOR_PORT` says otherwise.
pub const DEFAULT_PORT: u16 = 9297;
/// The shell container image, unless `R168_SHELL_IMAGE` says otherwise. It has sh, coreutils,
/// python3, jq and the AWS CLI.
pub const DEFAULT_SHELL_IMAGE: &str = "amazon/aws-cli:2.43.7";
/// Every shell container is named this plus the run id.
pub const CONTAINER_PREFIX: &str = "r168-shell-";
/// The most any one command may take. The model picks a per-command timeout, or none.
pub const MAX_SHELL_SECONDS: u64 = 300;
/// Exactly these built-in tools: no subagent (it would run tool calls the guard never sees), no
/// web access, no programmatic tool caller.
pub const BUILTIN_TOOLS: [BuiltinToolName; 4] = [
    BuiltinToolName::Shell,
    BuiltinToolName::Read,
    BuiltinToolName::Write,
    BuiltinToolName::Edit,
];

/// The shell image: `R168_SHELL_IMAGE`, else [`DEFAULT_SHELL_IMAGE`].
#[must_use]
pub fn shell_image() -> String {
    std::env::var("R168_SHELL_IMAGE").unwrap_or_else(|_| DEFAULT_SHELL_IMAGE.to_owned())
}
