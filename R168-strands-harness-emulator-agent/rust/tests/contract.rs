// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//! The Rust agent against `../tests/contract.json`: the same file the Python and TypeScript
//! tests read. Change a value there and this file fails until the Rust agent agrees.

mod common;

use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;

use serde_json::Value;

use common::{contract, fenced, scripted_agent, strings};
use r168::container::{KEEP_HOST_VARS, command_env, container_env, docker_run_args, is_kept};
use r168::guard::{RULES, check_text};
use r168::{BUILTIN_TOOLS, CONTAINER_PREFIX, DEFAULT_SHELL_IMAGE, MAX_SHELL_SECONDS};

#[test]
fn guard_reasons_are_the_nine_in_order() {
    let reasons: Vec<&str> = RULES.iter().map(|r| r.reason).collect();
    assert_eq!(reasons, strings(&contract()["guard"]["reasons"]));
}

#[test]
fn guard_decides_all_34_cases_like_the_reference() {
    let guard = &contract()["guard"];
    let paths = |key: &str| -> Vec<String> {
        guard[key]
            .as_array()
            .map(|a| {
                a.iter()
                    .filter_map(|c| c["path"].as_str().map(str::to_owned))
                    .collect()
            })
            .unwrap_or_default()
    };
    let blocked: Vec<String> = [strings(&guard["block"]), paths("block_file_tools")].concat();
    let allowed: Vec<String> = [strings(&guard["allow"]), paths("allow_file_tools")].concat();
    assert_eq!(blocked.len() + allowed.len(), 34);
    for text in &blocked {
        assert!(check_text(text).is_some(), "should be blocked: {text}");
    }
    for text in &allowed {
        assert_eq!(check_text(text), None, "should be allowed: {text}");
    }
}

fn fill(template: &str, values: &[(&str, &str)]) -> String {
    values.iter().fold(template.to_owned(), |t, (k, v)| {
        t.replace(&format!("{{{k}}}"), v)
    })
}

#[test]
fn docker_run_args_equal_the_filled_contract() {
    let (name, work, network, image) = (
        "r168-shell-12171030ab12",
        "/home/demo/out/work",
        "container:aws-emulator-9297",
        "amazon/aws-cli:2.43.7",
    );
    let values = [
        ("name", name),
        ("uid", "501"),
        ("gid", "20"),
        ("network", network),
        ("work", work),
        ("image", image),
    ];
    let expected: Vec<String> = strings(&contract()["container_args"])
        .iter()
        .map(|t| fill(t, &values))
        .collect();
    assert_eq!(
        docker_run_args(name, Path::new(work), network, image, "501:20"),
        expected
    );
}

#[test]
fn command_env_is_the_filled_contract_plus_the_kept_host_vars() {
    let contract = contract();
    let work = "/home/demo/out/work";
    let files = format!("{work}/.emulator");
    let values = [("port", "9297"), ("files", files.as_str()), ("work", work)];
    let mut expected: BTreeMap<String, String> = contract["container_env"]
        .as_object()
        .map(|o| {
            o.iter()
                .map(|(k, v)| (k.clone(), fill(v.as_str().unwrap_or_default(), &values)))
                .collect()
        })
        .unwrap_or_default();
    let host = [
        ("LANG", "en_US.UTF-8"),
        ("LC_ALL", "C"),
        ("TERM", "xterm"),
        ("TZ", "Europe/Paris"),
        ("PATH", "/usr/bin"),
        ("HOME", "/Users/someone"),
        ("AWS_PROFILE", "prod"),
        ("AWS_ACCESS_KEY_ID", "AKIAREAL"),
        ("OTHER_TOOL_TOKEN", "x"),
    ]
    .map(|(k, v)| (k.to_owned(), v.to_owned()));
    let kept: Vec<(String, String)> = host.iter().filter(|(k, _)| is_kept(k)).cloned().collect();
    for (k, v) in &kept {
        expected.insert(k.clone(), v.clone());
    }
    let env = command_env(&container_env(9297, Path::new(work)), kept, None)
        .unwrap_or_else(|e| panic!("{e}"));
    assert_eq!(env.into_iter().collect::<BTreeMap<_, _>>(), expected);
    assert_eq!(
        KEEP_HOST_VARS.to_vec(),
        strings(&contract["keep_host_vars"])
    );
}

#[tokio::test]
async fn the_agent_exposes_exactly_the_contract_tools() {
    let contract = contract();
    let builtin = strings(&contract["builtin_tools"]);
    let names: Vec<&str> = BUILTIN_TOOLS.iter().map(|t| t.as_str()).collect();
    assert_eq!(names, builtin);
    let expected: BTreeSet<String> = [builtin, strings(&contract["harness_added_tools"]["rust"])]
        .concat()
        .into_iter()
        .collect();
    let (shell, _) = fenced();
    let agent = scripted_agent(Vec::new(), shell.clone()).await;
    let exposed: BTreeSet<String> = agent.tools().iter().map(|t| t.name().to_owned()).collect();
    assert_eq!(exposed, expected);
    // The agent uses the given sandbox, not one of its own.
    let given = std::sync::Arc::as_ptr(&shell).cast::<()>();
    assert_eq!(std::sync::Arc::as_ptr(agent.sandbox()).cast::<()>(), given);
}

#[test]
fn image_prefix_and_timeout_match() {
    let contract = contract();
    assert_eq!(
        contract["shell_image_default"],
        Value::from(DEFAULT_SHELL_IMAGE)
    );
    assert_eq!(contract["container_prefix"], Value::from(CONTAINER_PREFIX));
    assert_eq!(
        contract["max_shell_seconds"].as_u64(),
        Some(MAX_SHELL_SECONDS)
    );
}
