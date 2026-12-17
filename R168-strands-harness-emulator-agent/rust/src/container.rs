// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//! The shell container's life: its `docker run` arguments, its environment, the Emulator files it
//! reads, and its removal on every exit path.

use std::collections::BTreeMap;
use std::fmt;
use std::fs::{DirBuilder, OpenOptions};
use std::io::Write;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::{Output, Stdio};
use std::time::Duration;

use strands::sandbox::validate_env_keys;

use crate::CONTAINER_PREFIX;

/// The three files the Emulator writes for its clients.
pub const EMULATOR_FILES: [&str; 3] = ["emulator_credentials", "config", "ca.pem"];
/// Host variables a command keeps. PATH, SHELL and TMPDIR are host paths, so the image's own
/// values are used instead. USER and LOGNAME are not kept: `~$USER` leads back to your home.
pub const KEEP_HOST_VARS: [&str; 4] = ["LANG", "LC_*", "TERM", "TZ"];

/// The shell container could not be started: Docker not running, no Emulator container, and so on.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ContainerError(pub String);

impl fmt::Display for ContainerError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

impl std::error::Error for ContainerError {}

/// The `docker run` argv for the shell container. It mounts the work directory and nothing else.
///
/// The work directory is mounted at the same path, so the paths in the prompt, the file tools and
/// verify.sh all agree. No host home, no `~/.aws`, no Docker socket. `user` is `uid:gid`, so files
/// in out/work stay yours, and the shell is never root.
#[must_use]
pub fn docker_run_args(
    name: &str,
    work: &Path,
    network: &str,
    image: &str,
    user: &str,
) -> Vec<String> {
    let work = work.display().to_string();
    let home = format!("HOME={work}");
    let mount = format!("{work}:{work}");
    [
        "docker",
        "run",
        "-d",
        "--rm",
        "--name",
        name,
        "--label",
        "demo=r168",
        "--user",
        user,
        "--cap-drop=ALL",
        "--security-opt",
        "no-new-privileges",
        "--read-only",
        "--tmpfs",
        "/tmp:rw,nosuid,nodev,size=64m",
        "--pids-limit",
        "256",
        "--memory",
        "1g",
        // The Emulator's certificate names only 127.0.0.1 and localhost, so the shell joins the
        // Emulator container's network namespace, where 127.0.0.1:<port> is the Emulator.
        "--network",
        network,
        "-e",
        &home,
        "-v",
        &mount,
        "-w",
        &work,
        "--entrypoint",
        "sleep",
        image,
        "infinity",
    ]
    .map(str::to_owned)
    .to_vec()
}

/// The variables from the AWS Emulator user guide, plus HOME. The file paths point at copies in
/// `<work>/.emulator`, never at your real home folder.
#[must_use]
pub fn container_env(port: u16, work: &Path) -> Vec<(String, String)> {
    let files = work.join(".emulator");
    let file = |name: &str| files.join(name).display().to_string();
    [
        ("AWS_ENDPOINT_URL", format!("https://127.0.0.1:{port}")),
        ("AWS_SHARED_CREDENTIALS_FILE", file("emulator_credentials")),
        ("AWS_CONFIG_FILE", file("config")),
        ("AWS_CA_BUNDLE", file("ca.pem")),
        ("NODE_EXTRA_CA_CERTS", file("ca.pem")),
        ("AWS_EC2_METADATA_DISABLED", "true".to_owned()),
        ("AWS_DISABLE_HOST_PREFIX_INJECTION", "true".to_owned()),
        ("AWS_REGION", "us-east-1".to_owned()),
        ("AWS_DEFAULT_REGION", "us-east-1".to_owned()),
        ("AWS_PAGER", String::new()),
        ("HOME", work.display().to_string()),
    ]
    .map(|(key, value)| (key.to_owned(), value))
    .to_vec()
}

/// A host variable name the command keeps: one of [`KEEP_HOST_VARS`], where `LC_*` is a prefix.
#[must_use]
pub fn is_kept(name: &str) -> bool {
    KEEP_HOST_VARS
        .iter()
        .any(|pattern| match pattern.strip_suffix('*') {
            Some(prefix) => name.starts_with(prefix),
            None => name == *pattern,
        })
}

/// The kept variables of this process, skipping any that is not valid UTF-8.
#[must_use]
pub fn kept_host_vars() -> Vec<(String, String)> {
    std::env::vars_os()
        .filter_map(|(k, v)| Some((k.into_string().ok()?, v.into_string().ok()?)))
        .filter(|(k, _)| is_kept(k))
        .collect()
}

/// The complete environment one command gets: the kept host variables, then the caller's
/// `extra`, then `fixed`, so the Emulator settings always win.
///
/// # Errors
/// `Invalid environment variable name: <name>` when a name is not `[A-Za-z_][A-Za-z0-9_]*`.
pub fn command_env(
    fixed: &[(String, String)],
    host: Vec<(String, String)>,
    extra: Option<Vec<(String, String)>>,
) -> strands::Result<Vec<(String, String)>> {
    let mut merged = BTreeMap::new();
    for (key, value) in host
        .into_iter()
        .chain(extra.unwrap_or_default())
        .chain(fixed.iter().cloned())
    {
        merged.insert(key, value);
    }
    let env: Vec<(String, String)> = merged.into_iter().collect();
    validate_env_keys(&env)?;
    Ok(env)
}

/// Where the running Emulator writes its credentials, config and certificate (your real home).
///
/// # Errors
/// When the home folder is unknown.
pub fn emulator_state_dir(port: u16) -> Result<PathBuf, ContainerError> {
    std::env::home_dir()
        .map(|home| home.join(".aws").join("emulator").join(port.to_string()))
        .ok_or_else(|| ContainerError("cannot find your home folder (HOME is not set)".into()))
}

/// Copies the Emulator's files into `dest` with mode 0600, rewriting every mention of the real
/// state folder to `dest`. A missing file is skipped, and `dest` is only created for a file.
///
/// # Errors
/// When a file cannot be read or written.
pub fn copy_emulator_files(port: u16, dest: &Path) -> Result<(), ContainerError> {
    let src = emulator_state_dir(port)?;
    let fail = |e: std::io::Error| ContainerError(format!("cannot copy the Emulator files: {e}"));
    for name in EMULATOR_FILES {
        let source = src.join(name);
        if !source.is_file() {
            continue;
        }
        DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(dest)
            .map_err(fail)?;
        let data = replace_bytes(
            &std::fs::read(&source).map_err(fail)?,
            src.display().to_string().as_bytes(),
            dest.display().to_string().as_bytes(),
        );
        let target = dest.join(name);
        let mut file = OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(&target)
            .map_err(fail)?;
        file.write_all(&data).map_err(fail)?;
        // `mode` applies only to a new file; an existing one keeps its old mode without this.
        std::fs::set_permissions(&target, std::fs::Permissions::from_mode(0o600)).map_err(fail)?;
    }
    Ok(())
}

fn replace_bytes(data: &[u8], from: &[u8], to: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(data.len());
    let mut i = 0;
    while i < data.len() {
        if !from.is_empty() && data[i..].starts_with(from) {
            out.extend_from_slice(to);
            i += from.len();
        } else {
            out.push(data[i]);
            i += 1;
        }
    }
    out
}

/// `uid:gid` of this process. The standard library has no `getuid`, and `libc` is not a
/// dependency here, so ask `id`.
///
/// # Errors
/// When `id` cannot run.
pub fn current_user() -> Result<String, ContainerError> {
    let id = |flag: &str| {
        std::process::Command::new("id")
            .arg(flag)
            .output()
            .ok()
            .filter(|out| out.status.success())
            .map(|out| String::from_utf8_lossy(&out.stdout).trim().to_owned())
            .ok_or_else(|| ContainerError(format!("cannot read your user id (id {flag} failed)")))
    };
    Ok(format!("{}:{}", id("-u")?, id("-g")?))
}

/// Name of the Emulator container that ../_shared/emulator/start-emulator.sh starts.
#[must_use]
pub fn emulator_container(port: u16) -> String {
    format!("aws-emulator-{port}")
}

/// Runs `docker <args>`, stopping the client after `timeout`.
async fn docker(args: &[&str], timeout: Duration) -> Result<Output, ContainerError> {
    let child = tokio::process::Command::new("docker")
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true)
        .spawn()
        .map_err(|_| {
            ContainerError("docker is not installed or not on PATH. Install Docker Desktop.".into())
        })?;
    match tokio::time::timeout(timeout, child.wait_with_output()).await {
        Ok(Ok(output)) => Ok(output),
        Ok(Err(e)) => Err(ContainerError(format!("docker {} failed: {e}", args[0]))),
        Err(_) => Err(ContainerError(format!(
            "docker {} did not answer in {}s. Is Docker running?",
            args[0],
            timeout.as_secs()
        ))),
    }
}

/// `container:<emulator>` when Docker runs and the Emulator container is up.
///
/// # Errors
/// When Docker is not running, or the Emulator container is not.
pub async fn emulator_network(port: u16) -> Result<String, ContainerError> {
    let info = docker(
        &["info", "--format", "{{.ServerVersion}}"],
        Duration::from_secs(30),
    )
    .await?;
    if !info.status.success() {
        return Err(ContainerError(
            "Docker is not running. The agent's shell runs in a container: start Docker Desktop \
             (or your Docker daemon) and retry."
                .into(),
        ));
    }
    let name = emulator_container(port);
    let state = docker(
        &["inspect", "--format", "{{.State.Running}}", &name],
        Duration::from_secs(30),
    )
    .await?;
    if String::from_utf8_lossy(&state.stdout).trim() != "true" {
        return Err(ContainerError(format!(
            "No running Emulator container {name}. The shell container joins its network. Start it \
             with EMULATOR_MODE=docker ../_shared/emulator/start-emulator.sh {port}"
        )));
    }
    Ok(format!("container:{name}"))
}

/// `r168-shell-[a-z0-9-]{1,40}`
#[must_use]
pub fn is_container_name(name: &str) -> bool {
    name.strip_prefix(CONTAINER_PREFIX).is_some_and(|rest| {
        (1..=40).contains(&rest.len())
            && rest
                .bytes()
                .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-')
    })
}

/// A running shell container. Dropping it runs `docker rm -f`, so the container goes on success,
/// on error and on a panic alike. Ctrl-C is the launcher's trap's job.
#[derive(Debug)]
pub struct ShellContainer {
    name: String,
}

impl ShellContainer {
    /// Starts the shell container. On failure, whatever was started is removed.
    ///
    /// # Errors
    /// When the name is invalid or `docker run` fails.
    pub async fn start(
        name: &str,
        work: &Path,
        network: &str,
        image: &str,
        user: &str,
    ) -> Result<Self, ContainerError> {
        if !is_container_name(name) {
            return Err(ContainerError(format!(
                "Container name must match {CONTAINER_PREFIX}[a-z0-9-]{{1,40}}, got '{name}'"
            )));
        }
        // Armed before `docker run`, so a timeout halfway through still removes the container.
        let container = Self {
            name: name.to_owned(),
        };
        let args = docker_run_args(name, work, network, image, user);
        let refs: Vec<&str> = args[1..].iter().map(String::as_str).collect();
        // The first run pulls the image.
        let started = docker(&refs, Duration::from_secs(600)).await?;
        if !started.status.success() {
            return Err(ContainerError(format!(
                "Could not start the shell container {name}: {}",
                String::from_utf8_lossy(&started.stderr).trim()
            )));
        }
        Ok(container)
    }

    /// The container's name.
    #[must_use]
    pub fn name(&self) -> &str {
        &self.name
    }
}

impl Drop for ShellContainer {
    fn drop(&mut self) {
        // Idempotent: the launcher's trap may run the same command later.
        let _ = std::process::Command::new("docker")
            .args(["rm", "-f", &self.name])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn kept_names_follow_the_patterns() {
        for (name, kept) in [
            ("LANG", true),
            ("LC_ALL", true),
            ("LC_", true),
            ("TERM", true),
            ("TZ", true),
            ("PATH", false),
            ("HOME", false),
            ("AWS_PROFILE", false),
            ("lang", false),
        ] {
            assert_eq!(is_kept(name), kept, "{name}");
        }
    }

    #[test]
    fn container_names() {
        assert!(is_container_name("r168-shell-12171030ab12"));
        assert!(!is_container_name("r168-shell-"));
        assert!(!is_container_name("r168-shell-ABC"));
        assert!(!is_container_name(&format!(
            "r168-shell-{}",
            "a".repeat(41)
        )));
    }

    #[test]
    fn caller_env_cannot_override_the_emulator() {
        let fixed = container_env(9297, Path::new("/w"));
        let env = command_env(
            &fixed,
            vec![("LANG".into(), "C".into())],
            Some(vec![
                ("AWS_ENDPOINT_URL".into(), "https://s3.amazonaws.com".into()),
                ("EXTRA".into(), "1".into()),
            ]),
        )
        .unwrap_or_default();
        let get = |k: &str| {
            env.iter()
                .find(|(key, _)| key == k)
                .map(|(_, v)| v.as_str())
        };
        assert_eq!(get("AWS_ENDPOINT_URL"), Some("https://127.0.0.1:9297"));
        assert_eq!(get("EXTRA"), Some("1"));
        assert_eq!(get("LANG"), Some("C"));
        let bad = command_env(&fixed, Vec::new(), Some(vec![("A B".into(), "x".into())]));
        assert!(bad.is_err_and(|e| e.to_string().contains("Invalid environment variable name")));
    }

    #[test]
    fn replace_rewrites_every_mention() {
        assert_eq!(replace_bytes(b"a/x a/x b", b"a/x", b"c"), b"c c b");
    }
}
