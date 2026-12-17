// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//! The agent's shell: two small types, because of one Rust rule.
//!
//! The SDK's `PosixShellSandbox` trait gives you the file operations (read, write, list, remove)
//! for free, as shell commands, once you write `execute_streaming`. We want those defaults, plus
//! a fence in front of them. In Python, the fence overrides `read_file` and calls
//! `super().read_file(...)`. A Rust override cannot call the default it replaces: there is no
//! `super`. So the fence IS the wrapper type:
//!
//! - [`Exec`] implements `PosixShellSandbox` with `docker exec`, and keeps the SDK's defaults.
//! - [`ContainerShell`] implements `Sandbox`: it checks every path, then delegates to the inner
//!   type's defaults.

use std::path::{Component, Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;

use futures::stream;
use strands::sandbox::{
    ExecuteOptions, ExecutionResult, ExecutionStream, ExecutionStreamItem, FileInfo,
    PosixShellSandbox, Sandbox,
};
use strands::{
    Error, Result, SandboxAbortError, SandboxPermissionError, SandboxTimeoutError, async_trait,
};

use crate::MAX_SHELL_SECONDS;
use crate::container::{
    ContainerError, command_env, container_env, copy_emulator_files, kept_host_vars,
};

/// The inner type: runs every command, and so every file operation, with `docker exec`.
///
/// `docker exec` passes only the `-e` variables given here, never this process's environment.
#[derive(Debug, Clone)]
pub struct Exec {
    container: String,
    user: String,
    workdir: String,
    env: Vec<(String, String)>,
}

impl Exec {
    /// Commands run in `container` as `user`, in `workdir`, with `env` (the contract's
    /// `container_env`) on top of the kept host variables.
    #[must_use]
    pub fn new(container: &str, user: &str, workdir: &Path, env: Vec<(String, String)>) -> Self {
        Self {
            container: container.to_owned(),
            user: user.to_owned(),
            workdir: workdir.display().to_string(),
            env,
        }
    }
}

/// The `docker exec` argv for one command.
#[must_use]
pub fn docker_exec_args(
    container: &str,
    user: &str,
    cwd: &str,
    env: &[(String, String)],
    command: &str,
) -> Vec<String> {
    let mut args: Vec<String> = ["docker", "exec", "--user", user, "-w", cwd]
        .map(str::to_owned)
        .to_vec();
    for (key, value) in env {
        args.extend(["-e".to_owned(), format!("{key}={value}")]);
    }
    args.extend([container, "/bin/sh", "-c", command].map(str::to_owned));
    args
}

/// The per-command limit: the caller's timeout, capped at [`MAX_SHELL_SECONDS`].
#[must_use]
pub fn capped(timeout: Option<Duration>) -> Duration {
    let max = Duration::from_secs(MAX_SHELL_SECONDS);
    timeout.map_or(max, |t| t.min(max))
}

impl PosixShellSandbox for Exec {
    fn execute_streaming(&self, command: &str, options: ExecuteOptions) -> ExecutionStream {
        let env = command_env(&self.env, kept_host_vars(), options.env);
        let cwd = options.cwd.unwrap_or_else(|| self.workdir.clone());
        let limit = capped(options.timeout);
        let signal = options.signal;
        let (container, user, command) = (
            self.container.clone(),
            self.user.clone(),
            command.to_owned(),
        );
        Box::pin(stream::once(async move {
            let args = docker_exec_args(&container, &user, &cwd, &env?, &command);
            let child = tokio::process::Command::new(&args[0])
                .args(&args[1..])
                .stdin(Stdio::null())
                .stdout(Stdio::piped())
                .stderr(Stdio::piped())
                .kill_on_drop(true)
                .spawn()?;
            let cancelled = async {
                match &signal {
                    Some(s) => s.cancelled().await,
                    None => std::future::pending().await,
                }
            };
            // A timeout stops the docker client. Removing the container at exit ends the command.
            let output = tokio::select! {
                out = child.wait_with_output() => out?,
                () = tokio::time::sleep(limit) => {
                    return Err(SandboxTimeoutError::new(limit.as_secs_f64()).into());
                }
                () = cancelled => return Err(SandboxAbortError::new().into()),
            };
            Ok::<_, Error>(ExecutionStreamItem::from(ExecutionResult::new(
                output.status.code().unwrap_or(1),
                String::from_utf8_lossy(&output.stdout),
                String::from_utf8_lossy(&output.stderr),
            )))
        }))
    }
}

/// The outer type: the fence. Every file path must be the work directory or inside it.
///
/// `S` is the inner shell: [`Exec`] in the agent, a fake one in the tests.
#[derive(Debug, Clone)]
pub struct ContainerShell<S = Exec> {
    inner: S,
    workdir: PathBuf,
}

impl ContainerShell<Exec> {
    /// The shell for a running container: copies the Emulator files into `<work>/.emulator` and
    /// gives every command the contract's environment.
    ///
    /// # Errors
    /// When the Emulator files cannot be copied.
    pub fn connect(
        container: &str,
        user: &str,
        port: u16,
        workdir: &Path,
    ) -> std::result::Result<Self, ContainerError> {
        copy_emulator_files(port, &workdir.join(".emulator"))?;
        let exec = Exec::new(container, user, workdir, container_env(port, workdir));
        Ok(Self::new(exec, workdir))
    }
}

impl<S: PosixShellSandbox> ContainerShell<S> {
    /// Fences `inner` to `workdir`, which must be absolute.
    #[must_use]
    pub fn new(inner: S, workdir: &Path) -> Self {
        Self {
            inner,
            workdir: workdir.to_path_buf(),
        }
    }

    /// `path` made absolute and normalised, or a permission error when it is outside the work
    /// directory. A lexical check: symlinks resolve inside the container, which holds nothing of
    /// yours.
    ///
    /// # Errors
    /// [`SandboxPermissionError`] naming the work directory.
    pub fn inside(&self, path: &str) -> Result<String> {
        let mut full = PathBuf::new();
        for part in self.workdir.join(path).components() {
            match part {
                Component::ParentDir => {
                    full.pop();
                }
                Component::CurDir => {}
                other => full.push(other),
            }
        }
        if full.starts_with(&self.workdir) {
            return Ok(full.display().to_string());
        }
        Err(SandboxPermissionError::new(format!(
            "{path} is outside the work directory {}. Only files under it are allowed.",
            self.workdir.display()
        ))
        .into())
    }
}

#[async_trait]
impl<S: PosixShellSandbox> Sandbox for ContainerShell<S> {
    fn execute_streaming(&self, command: &str, options: ExecuteOptions) -> ExecutionStream {
        PosixShellSandbox::execute_streaming(&self.inner, command, options)
    }

    fn execute_code_streaming(
        &self,
        code: &str,
        language: &str,
        options: ExecuteOptions,
    ) -> ExecutionStream {
        PosixShellSandbox::execute_code_streaming(&self.inner, code, language, options)
    }

    // Fence first, then the SDK's default on the inner type.
    async fn read_file(&self, path: &str) -> Result<Vec<u8>> {
        PosixShellSandbox::read_file(&self.inner, &self.inside(path)?).await
    }

    async fn write_file(&self, path: &str, content: &[u8]) -> Result<()> {
        PosixShellSandbox::write_file(&self.inner, &self.inside(path)?, content).await
    }

    async fn remove_file(&self, path: &str) -> Result<()> {
        PosixShellSandbox::remove_file(&self.inner, &self.inside(path)?).await
    }

    async fn list_files(&self, path: &str) -> Result<Vec<FileInfo>> {
        PosixShellSandbox::list_files(&self.inner, &self.inside(path)?).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exec_args_pass_only_the_given_variables() {
        let env = vec![("A".to_owned(), "1".to_owned())];
        assert_eq!(
            docker_exec_args("r168-shell-x", "1:2", "/w", &env, "ls"),
            [
                "docker",
                "exec",
                "--user",
                "1:2",
                "-w",
                "/w",
                "-e",
                "A=1",
                "r168-shell-x",
                "/bin/sh",
                "-c",
                "ls"
            ]
        );
    }

    #[test]
    fn the_cap_wins_over_a_longer_timeout() {
        assert_eq!(capped(None), Duration::from_secs(MAX_SHELL_SECONDS));
        assert_eq!(capped(Some(Duration::from_secs(5))), Duration::from_secs(5));
        assert_eq!(
            capped(Some(Duration::from_secs(9999))),
            Duration::from_secs(MAX_SHELL_SECONDS)
        );
    }
}
