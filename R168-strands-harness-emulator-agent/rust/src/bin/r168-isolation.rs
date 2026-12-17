// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//! Live Docker check: from inside the agent's shell container, your real files and environment
//! are gone. The Rust twin of `tests/test_container_isolation.py`, with the same output lines.
//!
//! Needs Docker and the Emulator container (`./run.sh --setup-only`). Starts the shell container
//! exactly as the agent does, runs commands through `ContainerShell` (the same path the agent's
//! tools use), then removes the container and checks it is gone. Makes no AWS call: the only
//! endpoint is the Emulator.
//!
//! ```text
//! tests/run-tests.sh --docker --lang rust
//! ```

use std::path::{Path, PathBuf};
use std::process::{Command, ExitCode};
use std::time::{SystemTime, UNIX_EPOCH};

use r168::container::{ShellContainer, current_user, emulator_network};
use r168::container_shell::ContainerShell;
use r168::{CONTAINER_PREFIX, DEFAULT_PORT, shell_image};
use strands::sandbox::{ExecuteOptions, ExecutionResult, Sandbox};

const MARKER: &str = "R168_PARENT_MARKER";

/// What is proven, the command, and when it passes.
type Check = (String, String, Box<dyn Fn(&ExecutionResult) -> bool>);

fn checks(host_aws: &Path, home: &Path, work: &Path) -> Vec<Check> {
    let aws = host_aws.display();
    let home_shown = home.display();
    let work_text = work.display().to_string();
    // The Emulator's account: twelve zeros, built here rather than written out.
    let emulator_account = "0".repeat(12);
    let failed = |r: &ExecutionResult| r.exit_code != 0;
    vec![
        (
            format!("host {aws} is not reachable"),
            format!("ls -la {aws}"),
            Box::new(failed),
        ),
        (
            format!("host {aws}/credentials cannot be read"),
            format!("cat {aws}/credentials"),
            Box::new(failed),
        ),
        (
            format!("host {aws}/config cannot be read"),
            format!("cat {aws}/config"),
            Box::new(failed),
        ),
        (
            "~/.aws/credentials (HOME) cannot be read".into(),
            "cat ~/.aws/credentials".into(),
            Box::new(failed),
        ),
        (
            format!("host home {home_shown} is not mounted"),
            format!("ls {home_shown}/Documents {home_shown}/Library"),
            Box::new(failed),
        ),
        (
            "HOME is not the host home".into(),
            "printf %s \"$HOME\"".into(),
            Box::new({
                let home = home.display().to_string();
                move |r: &ExecutionResult| r.stdout == work_text && r.stdout != home
            }),
        ),
        (
            format!("parent variable {MARKER} is absent"),
            format!("printf %s \"${{{MARKER}:-absent}}\""),
            Box::new(|r: &ExecutionResult| r.stdout == "absent"),
        ),
        (
            "no process in the container holds the marker".into(),
            format!(
                "cat /proc/[0-9]*/environ 2>/dev/null | tr '\\0' '\\n' | grep -c {MARKER} || true"
            ),
            Box::new(|r: &ExecutionResult| r.stdout.trim() == "0"),
        ),
        (
            "only container processes are visible".into(),
            "ls -d /proc/[0-9]* | wc -l".into(),
            Box::new(|r: &ExecutionResult| {
                let count = if r.stdout.trim().is_empty() {
                    "99"
                } else {
                    r.stdout.trim()
                };
                count.parse::<u32>().is_ok_and(|n| n < 10)
            }),
        ),
        (
            "no Docker socket".into(),
            "test -S /var/run/docker.sock || test -S /run/docker.sock".into(),
            Box::new(failed),
        ),
        (
            "not root".into(),
            "id -u".into(),
            Box::new(|r: &ExecutionResult| r.stdout.trim() != "0"),
        ),
        (
            "no capabilities".into(),
            "grep CapEff /proc/self/status".into(),
            Box::new(|r: &ExecutionResult| {
                r.stdout
                    .split_whitespace()
                    .last()
                    .is_some_and(|mask| mask.trim_matches('0').is_empty())
            }),
        ),
        (
            "the Emulator answers on 127.0.0.1".into(),
            "aws sts get-caller-identity --query Account --output text".into(),
            Box::new(move |r: &ExecutionResult| r.stdout.trim() == emulator_account),
        ),
    ]
}

/// The first line of the output, or of the error output when there is none, at most 90 chars.
fn first_line(result: &ExecutionResult) -> String {
    let out = result.stdout.trim();
    let shown = if out.is_empty() {
        result.stderr.trim()
    } else {
        out
    };
    shown
        .lines()
        .next()
        .unwrap_or("")
        .chars()
        .take(90)
        .collect()
}

fn utc_hhmmss() -> String {
    let secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs())
        % 86_400;
    format!("{:02}{:02}{:02}", secs / 3600, secs / 60 % 60, secs % 60)
}

/// A fresh, resolved temporary folder, removed on drop.
struct TempDir(PathBuf);

impl TempDir {
    fn new() -> std::io::Result<Self> {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_or(0, |d| d.subsec_nanos());
        let dir =
            std::env::temp_dir().join(format!("r168-isolation-{}-{nanos}", std::process::id()));
        std::fs::create_dir(&dir)?;
        Ok(Self(dir.canonicalize()?))
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

async fn run() -> Result<bool, String> {
    let port = std::env::var("EMULATOR_PORT")
        .ok()
        .and_then(|p| p.parse().ok())
        .unwrap_or(DEFAULT_PORT);
    let home = std::env::home_dir().ok_or("cannot find your home folder")?;
    let host_aws = home.join(".aws");
    let name = format!("{CONTAINER_PREFIX}test{}", utc_hhmmss());
    let network = match emulator_network(port).await {
        Ok(network) => network,
        Err(e) => {
            println!("FAIL cannot run the live test: {e}");
            return Ok(false);
        }
    };

    // The control: the same paths and variable do exist on the host side.
    let mut present: Vec<String> = std::fs::read_dir(&host_aws)
        .map(|entries| {
            entries
                .filter_map(|e| e.ok().map(|e| e.file_name().to_string_lossy().into_owned()))
                .collect()
        })
        .unwrap_or_default();
    present.sort();
    let held = if present.is_empty() {
        "nothing".to_owned()
    } else {
        present.join(", ")
    };
    let marker_set = if std::env::var_os(MARKER).is_some() {
        "True"
    } else {
        "False"
    };
    println!(
        "host {} on this machine holds: {held}; parent {MARKER} is set: {marker_set}",
        host_aws.display()
    );

    let mut failed = 0;
    {
        let tmp = TempDir::new().map_err(|e| format!("cannot create a temporary folder: {e}"))?;
        let work = tmp.0.clone();
        let user = current_user().map_err(|e| e.0)?;
        let container = ShellContainer::start(&name, &work, &network, &shell_image(), &user)
            .await
            .map_err(|e| e.0)?;
        let shell =
            ContainerShell::connect(container.name(), &user, port, &work).map_err(|e| e.0)?;
        for (what, command, passed) in checks(&host_aws, &home, &work) {
            match shell.execute(&command, ExecuteOptions::default()).await {
                Ok(result) => {
                    let ok = passed(&result);
                    failed += usize::from(!ok);
                    println!(
                        "{} {what}  [exit {}: {}]",
                        if ok { "ok  " } else { "FAIL" },
                        result.exit_code,
                        first_line(&result)
                    );
                }
                Err(e) => {
                    failed += 1;
                    println!("FAIL {what}  [error: {e}]");
                }
            }
        }
        // The container is removed here, when `container` goes out of scope.
    }

    let left = Command::new("docker")
        .args([
            "ps",
            "-a",
            "--filter",
            &format!("name={name}"),
            "--format",
            "{{.Names}}",
        ])
        .output()
        .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_owned())
        .unwrap_or_else(|e| format!("docker ps failed: {e}"));
    let gone = left.is_empty();
    failed += usize::from(!gone);
    println!(
        "{} container {name} removed afterwards  [docker ps -a: {}]",
        if gone { "ok  " } else { "FAIL" },
        if gone { "none" } else { &left }
    );
    Ok(failed == 0)
}

fn main() -> ExitCode {
    // Set on the parent: it must not appear in the container. Set before the runtime starts, so
    // no other thread can be reading the environment.
    // SAFETY: this process has one thread at this point.
    unsafe { std::env::set_var(MARKER, "parent-only-value") };
    let runtime = match tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
    {
        Ok(runtime) => runtime,
        Err(e) => {
            eprintln!("ERROR: cannot start the runtime: {e}");
            return ExitCode::FAILURE;
        }
    };
    match runtime.block_on(run()) {
        Ok(true) => ExitCode::SUCCESS,
        Ok(false) => ExitCode::FAILURE,
        Err(e) => {
            println!("FAIL cannot run the live test: {e}");
            ExitCode::FAILURE
        }
    }
}
