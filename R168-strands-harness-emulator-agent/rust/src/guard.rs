// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//! The guard: a deterministic check on what the model typed, run before every tool call.
//!
//! It refuses text that would try to leave the Emulator or delete things. It is a speed bump,
//! not a boundary: it reads text, so a determined model can spell any of these another way. The
//! container is the boundary.
//!
//! The nine rules are the reference's `GUARD_RULES`, in the same order. Each Python pattern is
//! quoted above its matcher. The `regex` crate has no lookaround, so each rule is a small
//! hand-written matcher over the characters instead.

use serde_json::Value;

/// One guard rule: the reason it prints, and the matcher that looks for it.
#[derive(Debug, Clone, Copy)]
pub struct Rule {
    /// Why the call is cancelled, completing "this command ...".
    pub reason: &'static str,
    matches: fn(&[char]) -> bool,
}

/// The nine rules, in the order they are tried. The first match cancels the call.
pub const RULES: [Rule; 9] = [
    Rule {
        reason: "uses an AWS profile (the shell must only use the Emulator)",
        matches: profile,
    },
    Rule {
        reason: "points the AWS CLI at a non-local endpoint",
        matches: endpoint,
    },
    Rule {
        reason: "changes the Emulator settings",
        matches: changes_setting,
    },
    Rule {
        reason: "sets an AWS variable (the Emulator settings are fixed)",
        matches: sets_variable,
    },
    Rule {
        reason: "reads or writes a .aws folder (your real credentials live there)",
        matches: aws_folder,
    },
    Rule {
        reason: "reads a credentials file (your real credentials live in one)",
        matches: credentials,
    },
    Rule {
        reason: "calls the instance metadata service (it holds real credentials on EC2)",
        matches: metadata,
    },
    Rule {
        reason: "reads another process's environment (the parent holds your real sign-in)",
        matches: process_environment,
    },
    Rule {
        reason: "deletes files recursively",
        matches: deletes_recursively,
    },
];

/// The reason of the first rule that matches `text`, or `None` when the call may run.
#[must_use]
pub fn check_text(text: &str) -> Option<&'static str> {
    let chars: Vec<char> = text.chars().collect();
    RULES
        .iter()
        .find(|rule| (rule.matches)(&chars))
        .map(|rule| rule.reason)
}

/// What the model is told when its call is cancelled.
#[must_use]
pub fn cancel_message(reason: &str) -> String {
    format!(
        "Blocked by the demo's safety hook: this command {reason}. Use the AWS CLI as configured, \
         in the current directory."
    )
}

/// The text the guard reads from a tool's input: its `command`, else `code`, else `path`.
///
/// Like the reference's `a or b or c`, an empty value falls through to the next key. A value
/// that is not a string is checked as its JSON text, so a list of commands is still read.
#[must_use]
pub fn tool_text(input: &Value) -> String {
    let Some(object) = input.as_object() else {
        return input.to_string();
    };
    ["command", "code", "path"]
        .iter()
        .filter_map(|key| object.get(*key))
        .find(|value| truthy(value))
        .map(|value| {
            value
                .as_str()
                .map_or_else(|| value.to_string(), str::to_owned)
        })
        .unwrap_or_default()
}

fn truthy(value: &Value) -> bool {
    match value {
        Value::Null => false,
        Value::Bool(b) => *b,
        Value::Number(n) => n.as_f64().is_some_and(|f| f != 0.0),
        Value::String(s) => !s.is_empty(),
        Value::Array(a) => !a.is_empty(),
        Value::Object(o) => !o.is_empty(),
    }
}

// ---------------------------------------------------------------- small character helpers

/// Python's `\w`: a letter, a digit or an underscore.
fn is_word(c: char) -> bool {
    c.is_alphanumeric() || c == '_'
}

/// `word` starts at index `i`.
fn at(text: &[char], i: usize, word: &str) -> bool {
    (i..)
        .zip(word.chars())
        .all(|(k, w)| text.get(k) == Some(&w))
}

/// Every index where `word` starts.
fn starts<'a>(text: &'a [char], word: &'a str) -> impl Iterator<Item = usize> + 'a {
    (0..text.len()).filter(move |i| at(text, *i, word))
}

/// `\b` before index `i`, when `text[i]` is a word character.
fn word_start(text: &[char], i: usize) -> bool {
    i == 0 || !is_word(text[i - 1])
}

/// `\b` at index `i`, after a word character.
fn word_end(text: &[char], i: usize) -> bool {
    text.get(i).is_none_or(|c| !is_word(*c))
}

/// The char before `i` is not in the ASCII class `extra` plus `[A-Za-z0-9]`: a lookbehind.
fn not_after(text: &[char], i: usize, extra: char) -> bool {
    i == 0 || !(text[i - 1].is_ascii_alphanumeric() || text[i - 1] == extra)
}

/// The end of the `[^;&|\n]*` run that starts at `from`.
fn segment_end(text: &[char], from: usize) -> usize {
    text[from..]
        .iter()
        .position(|c| matches!(c, ';' | '&' | '|' | '\n'))
        .map_or(text.len(), |n| from + n)
}

/// `(?:^|[\s;&|(])` before index `i`, with `extra` added to the class.
fn after_separator(text: &[char], i: usize, extra: &[char]) -> bool {
    i == 0 || {
        let c = text[i - 1];
        c.is_whitespace() || matches!(c, ';' | '&' | '|' | '(') || extra.contains(&c)
    }
}

// ---------------------------------------------------------------- the nine matchers

/// `--profile\b`
fn profile(text: &[char]) -> bool {
    starts(text, "--profile").any(|i| word_end(text, i + 9))
}

/// `https?://(127\.0\.0\.1|localhost)[:/]` at index `i`.
fn local_url(text: &[char], i: usize) -> bool {
    ["http://", "https://"].iter().any(|scheme| {
        let host = i + scheme.len();
        at(text, i, scheme)
            && ["127.0.0.1", "localhost"].iter().any(|name| {
                at(text, host, name) && matches!(text.get(host + name.len()), Some(':' | '/'))
            })
    })
}

/// `--endpoint-url[=\s]+(?!https?://(127\.0\.0\.1|localhost)[:/])\S+`
fn endpoint(text: &[char]) -> bool {
    starts(text, "--endpoint-url").any(|i| {
        let from = i + 14;
        let run = text[from..]
            .iter()
            .take_while(|c| **c == '=' || c.is_whitespace())
            .count();
        // The regex can give back part of the separator run, so every split point counts.
        (from + 1..=from + run)
            .any(|p| text.get(p).is_some_and(|c| !c.is_whitespace()) && !local_url(text, p))
    })
}

/// `AWS_\w+` at index `i`.
fn aws_variable(text: &[char], i: usize) -> bool {
    at(text, i, "AWS_") && text.get(i + 4).is_some_and(|c| is_word(*c))
}

/// `\b(unset|export|env|declare|typeset|readonly)\b[^;&|\n]*\bAWS_\w+`
fn changes_setting(text: &[char]) -> bool {
    ["unset", "export", "env", "declare", "typeset", "readonly"]
        .iter()
        .any(|word| {
            starts(text, word).any(|i| {
                let after = i + word.len();
                word_start(text, i)
                    && word_end(text, after)
                    && (after..segment_end(text, after))
                        .any(|k| word_start(text, k) && aws_variable(text, k))
            })
        })
}

/// `(?:^|[\s;&|(])AWS_\w+=`
fn sets_variable(text: &[char]) -> bool {
    starts(text, "AWS_").any(|i| {
        let name = text[i + 4..].iter().take_while(|c| is_word(**c)).count();
        after_separator(text, i, &[]) && name > 0 && text.get(i + 4 + name) == Some(&'=')
    })
}

/// `(?<![A-Za-z0-9-])\.aws\b`, which keeps hostnames such as docs.aws.amazon.com out.
fn aws_folder(text: &[char]) -> bool {
    starts(text, ".aws").any(|i| not_after(text, i, '-') && word_end(text, i + 4))
}

/// `(?<![A-Za-z0-9_])credentials\b`, which also catches `~/.a""ws/credentials`.
fn credentials(text: &[char]) -> bool {
    starts(text, "credentials").any(|i| not_after(text, i, '_') && word_end(text, i + 11))
}

/// `169\.254\.169\.254|169\.254\.170\.2|fd00:ec2::254`
fn metadata(text: &[char]) -> bool {
    ["169.254.169.254", "169.254.170.2", "fd00:ec2::254"]
        .iter()
        .any(|address| starts(text, address).next().is_some())
}

/// `environ\b|(?:^|[\s;&|(/])ps(?:\s|$)|\b(pgrep|lsof|sysctl)\b`
fn process_environment(text: &[char]) -> bool {
    let environ = starts(text, "environ").any(|i| word_end(text, i + 7));
    let ps = starts(text, "ps").any(|i| {
        after_separator(text, i, &['/']) && text.get(i + 2).is_none_or(|c| c.is_whitespace())
    });
    let tools = ["pgrep", "lsof", "sysctl"].iter().any(|word| {
        starts(text, word).any(|i| word_start(text, i) && word_end(text, i + word.len()))
    });
    environ || ps || tools
}

/// `\brm\s+(-[a-zA-Z]*r|--recursive)|\bfind\b[^;&|\n]*\s-delete\b|\brmtree\b`
fn deletes_recursively(text: &[char]) -> bool {
    let rm = starts(text, "rm").any(|i| {
        let gap = text[i + 2..]
            .iter()
            .take_while(|c| c.is_whitespace())
            .count();
        let flag = i + 2 + gap;
        let mut letters = text[(flag + 1).min(text.len())..]
            .iter()
            .take_while(|c| c.is_ascii_alphabetic());
        word_start(text, i)
            && gap > 0
            && (at(text, flag, "--recursive")
                || (text.get(flag) == Some(&'-') && letters.any(|c| *c == 'r')))
    });
    let find = starts(text, "find").any(|i| {
        let after = i + 4;
        // The whitespace before -delete may itself be the newline that ends the segment.
        let last = segment_end(text, after).min(text.len().saturating_sub(1));
        word_start(text, i)
            && word_end(text, after)
            && (after..=last).any(|q| {
                text.get(q).is_some_and(|c| c.is_whitespace())
                    && at(text, q + 1, "-delete")
                    && word_end(text, q + 8)
            })
    });
    let rmtree = starts(text, "rmtree").any(|i| word_start(text, i) && word_end(text, i + 6));
    rm || find || rmtree
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn tool_text_reads_command_then_code_then_path() {
        assert_eq!(tool_text(&json!({"command": "ls", "path": "/x"})), "ls");
        assert_eq!(
            tool_text(&json!({"command": "", "code": "print(1)"})),
            "print(1)"
        );
        assert_eq!(tool_text(&json!({"path": "/w/a.md"})), "/w/a.md");
        assert_eq!(
            tool_text(&json!({"command": ["rm", "-rf"]})),
            r#"["rm","-rf"]"#
        );
        assert_eq!(tool_text(&json!({"content": "x"})), "");
    }

    #[test]
    fn edges_the_contract_does_not_pin() {
        for (text, blocked) in [
            ("aws s3 ls --profiles", false),
            ("aws s3 ls --endpoint-url =http://127.0.0.1:1", true),
            ("aws s3 ls --endpoint-url=http://localhost/", false),
            ("myenv AWS_X", false),
            ("xAWS_REGION=1", false),
            ("find . -name x; echo -delete", false),
            ("find .\n-delete", true),
            ("rm -f one.txt", false),
            ("rm -Rf x", false),
            ("echo ps", true),
            ("echo apps", false),
            ("cat ~/.AWS/config", false),
            ("my.aws-thing", false),
            ("docs.aws.amazon.com", false),
        ] {
            assert_eq!(check_text(text).is_some(), blocked, "{text}");
        }
    }
}
