// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//! The R168 agent. `run.sh --lang rust` runs it; see `r168::agent` for the arguments.

use std::process::ExitCode;

#[tokio::main]
async fn main() -> ExitCode {
    let argv = std::env::args_os()
        .skip(1)
        .map(|a| a.to_string_lossy().into_owned())
        .collect();
    r168::agent::main(argv).await
}
