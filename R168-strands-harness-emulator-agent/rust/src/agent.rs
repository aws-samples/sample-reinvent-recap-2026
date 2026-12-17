// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//! The agent: arguments, preflight, the harness with the guard hook, and the terminal output.
//!
//! ```text
//! r168-agent --run-id 2612071530ab [--task task.md] [--model bedrock/...] [--port 9297]
//!            [--workdir out/work]
//! ```

use std::fs::OpenOptions;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::sync::Arc;
use std::time::{Instant, SystemTime, UNIX_EPOCH};

use strands::sandbox::Sandbox;
use strands::{Agent, BeforeToolCallEvent, ModelSource};
use strands_harness::{HarnessAgentOptions, create_harness};

use crate::container::{ShellContainer, current_user, emulator_network, emulator_state_dir};
use crate::container_shell::ContainerShell;
use crate::guard::{cancel_message, check_text, tool_text};
use crate::{BUILTIN_TOOLS, CONTAINER_PREFIX, DEFAULT_MODEL, DEFAULT_PORT, shell_image};

/// The domain block the harness appends to its own prompt.
pub const INSTRUCTIONS: &str = "\
You are running a live demo. Every AWS CLI command you run goes to the AWS Emulator, a local
emulator of the AWS APIs, never to a real AWS account. Work only in the current directory, only
use the AWS CLI and files here, do not install anything, and do not delete anything. The file
tools need absolute paths, and only paths inside the current directory work.
Keep your commentary short: say what you are about to do in one line, then do it.
";

const USAGE: &str = "usage: r168-agent --run-id ID [--task FILE] [--model bedrock/<model id>] \
                     [--port N] [--workdir DIR]";

/// The demo folder: the parent of this crate.
fn demo_dir() -> &'static Path {
    let manifest = Path::new(env!("CARGO_MANIFEST_DIR"));
    manifest.parent().unwrap_or(manifest)
}

/// The command line, with the reference's defaults applied.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Args {
    /// Task text file; every `{RUN_ID}` in it is replaced by the run id.
    pub task: PathBuf,
    /// Suffix for resource names.
    pub run_id: String,
    /// `bedrock/<model id>`.
    pub model: String,
    /// The Emulator port.
    pub port: u16,
    /// Where the agent works, mounted into the container at the same path.
    pub workdir: PathBuf,
}

/// Why the run stopped: the exit code and the text after `ERROR: `.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Failure {
    /// 2 for a usage, preflight or container error, 1 for any other.
    pub code: u8,
    /// What went wrong.
    pub message: String,
}

fn usage_error(message: impl Into<String>) -> Failure {
    Failure {
        code: 2,
        message: message.into(),
    }
}

/// Parses the arguments by hand: `--flag value` or `--flag=value`. `None` means `--help`.
///
/// # Errors
/// An unknown or incomplete argument, a missing `--run-id`, or a bad port, with exit code 2.
pub fn parse_args(argv: &[String]) -> Result<Option<Args>, Failure> {
    let mut task = demo_dir().join("task.md");
    let mut run_id = None;
    let mut model = std::env::var("R168_MODEL").unwrap_or_else(|_| DEFAULT_MODEL.to_owned());
    let mut port = std::env::var("EMULATOR_PORT").unwrap_or_else(|_| DEFAULT_PORT.to_string());
    let mut workdir = demo_dir().join("out").join("work");
    let mut rest = argv.iter();
    while let Some(arg) = rest.next() {
        if arg == "-h" || arg == "--help" {
            return Ok(None);
        }
        if arg == "--unsafe-host-shell" {
            return Err(usage_error(
                "--unsafe-host-shell exists in the Python agent only; this agent always uses the container.",
            ));
        }
        let (flag, inline) = match arg.split_once('=') {
            Some((flag, value)) => (flag, Some(value.to_owned())),
            None => (arg.as_str(), None),
        };
        if !matches!(
            flag,
            "--task" | "--run-id" | "--model" | "--port" | "--workdir"
        ) {
            return Err(usage_error(format!(
                "unrecognized argument: {arg}\n{USAGE}"
            )));
        }
        let value = match inline.or_else(|| rest.next().cloned()) {
            Some(value) => value,
            None => return Err(usage_error(format!("{flag} needs a value\n{USAGE}"))),
        };
        match flag {
            "--task" => task = PathBuf::from(value),
            "--run-id" => run_id = Some(value),
            "--model" => model = value,
            "--port" => port = value,
            _ => workdir = PathBuf::from(value),
        }
    }
    let Some(run_id) = run_id else {
        return Err(usage_error(format!("--run-id is required\n{USAGE}")));
    };
    let port = port
        .parse()
        .map_err(|_| usage_error(format!("--port must be a port number, got '{port}'")))?;
    Ok(Some(Args {
        task,
        run_id,
        model,
        port,
        workdir,
    }))
}

/// `[a-z0-9]{1,32}`
#[must_use]
pub fn is_run_id(run_id: &str) -> bool {
    (1..=32).contains(&run_id.len())
        && run_id
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit())
}

/// A Bedrock model: `bedrock/<model id>`, or a bare id, which the harness also sends to Bedrock.
/// The harness routes any other `provider/` prefix to that provider.
#[must_use]
pub fn is_bedrock_model(model: &str) -> bool {
    model
        .split_once('/')
        .is_none_or(|(provider, _)| provider == "bedrock")
}

/// The checks that need no Docker, in the reference's order.
///
/// # Errors
/// The first check that fails, with exit code 2.
pub fn preflight(args: &Args) -> Result<(), Failure> {
    if !is_run_id(&args.run_id) {
        return Err(usage_error(
            "--run-id must be 1 to 32 lowercase letters or digits.",
        ));
    }
    if !is_bedrock_model(&args.model) {
        return Err(usage_error(format!(
            "--model must be a Bedrock model, bedrock/<model id>, got '{}'. This agent only calls Amazon Bedrock.",
            args.model
        )));
    }
    let state = emulator_state_dir(args.port).map_err(|e| usage_error(e.0))?;
    if !state.join("emulator_credentials").exists() {
        return Err(usage_error(format!(
            "no Emulator running on port {0}. Start it with ../_shared/emulator/start-emulator.sh {0}",
            args.port
        )));
    }
    if std::env::var_os("AWS_ENDPOINT_URL").is_some_and(|v| !v.is_empty()) {
        return Err(usage_error(
            "AWS_ENDPOINT_URL is set in this shell, so the model would call the Emulator instead of Bedrock. Unset it.",
        ));
    }
    Ok(())
}

/// Python's `str.splitlines()` on `str.strip()`: the lines the tool-call printout shows.
fn shown_lines(text: &str) -> Vec<&str> {
    let is_space = |c: char| c.is_whitespace() || ('\x1c'..='\x1f').contains(&c);
    let text = text.trim_matches(is_space);
    if text.is_empty() {
        return Vec::new();
    }
    let breaks = |c: char| {
        matches!(
            c,
            '\n' | '\r'
                | '\x0b'
                | '\x0c'
                | '\x1c'
                | '\x1d'
                | '\x1e'
                | '\u{85}'
                | '\u{2028}'
                | '\u{2029}'
        )
    };
    let mut lines = Vec::new();
    let mut start = 0;
    let mut chars = text.char_indices().peekable();
    while let Some((i, c)) = chars.next() {
        if breaks(c) {
            lines.push(&text[start..i]);
            let mut end = i + c.len_utf8();
            if c == '\r' && chars.peek().is_some_and(|(_, n)| *n == '\n') {
                chars.next();
                end += 1;
            }
            start = end;
        }
    }
    if start < text.len() {
        lines.push(&text[start..]);
    }
    lines
}

fn first_chars(line: &str) -> String {
    line.chars().take(160).collect()
}

/// `HH:MM:SS` in UTC. The standard library has no time zones, so the log says `Z`.
fn utc_clock() -> String {
    let secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs())
        % 86_400;
    format!("{:02}:{:02}:{:02}Z", secs / 3600, secs / 60 % 60, secs % 60)
}

/// Prints what the agent is about to run, and cancels it if it breaks a guard rule.
///
/// Runs on every tool, not only the shell: the file tools carry a path too.
pub fn guard_and_print(event: &mut BeforeToolCallEvent, tool_log: Option<&Path>) {
    let tool_use = event.tool_use();
    let name = tool_use.name.clone();
    let text = tool_text(&tool_use.input);
    if let Some(log) = tool_log {
        let input = serde_json::to_string_pretty(&tool_use.input).unwrap_or_default();
        // One write per entry: the harness runs tool calls concurrently, and `write!` on a
        // file makes one system call per piece, so two entries would interleave.
        let entry = format!("### {} {name}\n{input}\n\n", utc_clock());
        let written = OpenOptions::new()
            .append(true)
            .create(true)
            .open(log)
            .and_then(|mut f| f.write_all(entry.as_bytes()));
        if let Err(e) = written {
            eprintln!("WARNING: cannot write the tool log {}: {e}", log.display());
        }
    }
    // Built whole and printed once, so concurrent tool calls cannot interleave their lines.
    let shown = shown_lines(&text);
    let mut out = format!(
        "\n  [{name}] {}\n",
        shown.first().map(|l| first_chars(l)).unwrap_or_default()
    );
    for line in shown.iter().skip(1).take(5) {
        out.push_str(&format!("          {}\n", first_chars(line)));
    }
    if shown.len() > 6 {
        out.push_str(&format!("          ... ({} more lines)\n", shown.len() - 6));
    }
    if let Some(reason) = check_text(&text) {
        event.set_cancel(cancel_message(reason));
        out.push_str(&format!("  BLOCKED by hook: {reason}\n"));
    }
    print!("{out}");
    let _ = std::io::stdout().flush();
}

/// The harness agent with the given shell and the guard hook. Makes no model call.
///
/// # Errors
/// When the harness cannot be built, for example an unknown model.
pub async fn build_agent(
    model: impl Into<ModelSource>,
    sandbox: Arc<dyn Sandbox>,
    tool_log: Option<PathBuf>,
) -> strands::Result<Agent> {
    let agent = create_harness(
        HarnessAgentOptions::builder()
            .model(model.into())
            .instructions(INSTRUCTIONS)
            .builtin_tools(BUILTIN_TOOLS.to_vec())
            .session(false) // each demo run starts fresh
            .memory(false) // and remembers nothing between runs
            .skills(false)
            .sandbox(sandbox)
            .build(),
    )
    .await?;
    let _keep = agent.add_hook(move |event: &mut BeforeToolCallEvent| {
        guard_and_print(event, tool_log.as_deref());
    });
    Ok(agent)
}

/// Runs the agent on `task` and prints the time, the tool calls and the token usage.
///
/// # Errors
/// When the harness cannot be built or the model call fails.
pub async fn run_task(
    model: &str,
    sandbox: Arc<dyn Sandbox>,
    task: &str,
    label: &str,
    tool_log: Option<PathBuf>,
) -> strands::Result<()> {
    let mut agent = build_agent(model.to_owned(), sandbox, tool_log).await?;
    let cwd = std::env::current_dir().map_or_else(|_| "?".to_owned(), |d| d.display().to_string());
    println!("Model: {model}   Shell: {label}   Work dir: {cwd}\n");
    let started = Instant::now();
    agent.invoke(task).await?;
    let elapsed = started.elapsed().as_secs_f64();

    let metrics = agent.metrics();
    let usage = metrics.accumulated_usage;
    let tool_calls: u64 = metrics.tool_metrics.iter().map(|(_, m)| m.call_count).sum();
    let cache = match usage.cache_read_input_tokens {
        Some(c) if c != 0 => format!("  cache read: {c}"),
        _ => String::new(),
    };
    println!("\n{}", "-".repeat(72));
    println!(
        "Agent finished in {elapsed:.0}s  |  tool calls: {tool_calls}  |  tokens in: {}  out: {}{cache}",
        usage.input_tokens, usage.output_tokens
    );
    Ok(())
}

/// The whole run. Returns only after the shell container is removed.
async fn run(argv: &[String]) -> Result<(), Failure> {
    let Some(args) = parse_args(argv)? else {
        println!("{USAGE}");
        return Ok(());
    };
    preflight(&args)?;
    let task = std::fs::read_to_string(&args.task)
        .map_err(|e| {
            usage_error(format!(
                "cannot read the task file {}: {e}",
                args.task.display()
            ))
        })?
        .replace("{RUN_ID}", &args.run_id);
    let io = |e: std::io::Error| usage_error(format!("cannot prepare the work directory: {e}"));
    std::fs::create_dir_all(&args.workdir).map_err(io)?;
    let work = args.workdir.canonicalize().map_err(io)?;
    let tool_log = work.parent().unwrap_or(&work).join("tool-calls.log");
    std::fs::write(
        &tool_log,
        format!(
            "# Tool calls, run {}, model {}\n\n",
            args.run_id, args.model
        ),
    )
    .map_err(io)?;
    std::env::set_current_dir(&work).map_err(io)?; // the shell and the file tools start here

    let container_failure = |e: crate::container::ContainerError| usage_error(e.0);
    let network = emulator_network(args.port)
        .await
        .map_err(container_failure)?;
    let user = current_user().map_err(container_failure)?;
    let image = shell_image();
    let name = format!("{CONTAINER_PREFIX}{}", args.run_id);
    // Dropped at the end of this function, on success, on error and on a panic.
    let container = ShellContainer::start(&name, &work, &network, &image, &user)
        .await
        .map_err(container_failure)?;
    let shell = ContainerShell::connect(container.name(), &user, args.port, &work)
        .map_err(container_failure)?;
    let label = format!("Docker container {} ({image})", container.name());
    run_task(&args.model, Arc::new(shell), &task, &label, Some(tool_log))
        .await
        .map_err(|e| Failure {
            code: 1,
            message: e.to_string(),
        })
}

/// The `r168-agent` binary: runs, prints `ERROR: <text>` on failure, and returns the exit code.
pub async fn main(argv: Vec<String>) -> ExitCode {
    match run(&argv).await {
        Ok(()) => ExitCode::SUCCESS,
        Err(failure) => {
            eprintln!("ERROR: {}", failure.message);
            ExitCode::from(failure.code)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn argv(args: &[&str]) -> Vec<String> {
        args.iter().map(|s| (*s).to_owned()).collect()
    }

    #[test]
    fn flags_take_a_space_or_an_equals_sign() {
        let parsed = parse_args(&argv(&[
            "--run-id=abc1",
            "--port",
            "9399",
            "--task",
            "/t.md",
        ]));
        let args = parsed.ok().flatten();
        assert_eq!(args.as_ref().map(|a| a.run_id.as_str()), Some("abc1"));
        assert_eq!(args.as_ref().map(|a| a.port), Some(9399));
        assert_eq!(args.map(|a| a.task), Some(PathBuf::from("/t.md")));
        assert_eq!(parse_args(&argv(&["--help"])), Ok(None));
        assert!(parse_args(&argv(&["--port", "9297"])).is_err());
        assert!(parse_args(&argv(&["--run-id", "a", "--port", "x"])).is_err());
        assert!(parse_args(&argv(&["--run-id", "a", "--bogus", "1"])).is_err());
        assert!(parse_args(&argv(&["--run-id", "a", "--unsafe-host-shell"])).is_err());
    }

    #[test]
    fn run_ids_and_models() {
        assert!(is_run_id("2612071530ab"));
        assert!(!is_run_id("ABC"));
        assert!(!is_run_id(""));
        assert!(!is_run_id(&"a".repeat(33)));
        assert!(is_bedrock_model(
            "bedrock/global.anthropic.claude-sonnet-5-5"
        ));
        assert!(is_bedrock_model("global.anthropic.claude-sonnet-5-5"));
        assert!(!is_bedrock_model("openai/gpt-5"));
        assert!(!is_bedrock_model("anthropic/claude"));
    }

    #[test]
    fn printout_lines_follow_python_splitlines() {
        assert_eq!(shown_lines("  a\r\nb\rc\n\n"), ["a", "b", "c"]);
        assert_eq!(shown_lines("a\n\nb"), ["a", "", "b"]);
        assert!(shown_lines(" \n ").is_empty());
        assert_eq!(first_chars(&"x".repeat(200)).len(), 160);
    }
}
