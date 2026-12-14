// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0

//! R048 refund agent: a Strands Rust agent whose only tool is `issue_refund` on an AgentCore
//! gateway. AWS Greenlight writes the gateway's policies; this agent just gets allowed or denied.
//!
//! ```text
//! r048-greenlight-agent ask "TASK"                          the agent (Bedrock model) handles one task
//! r048-greenlight-agent call AMOUNT ORDER_ID [APPROVED_BY]  one direct tool call, no model
//! ```
//!
//! Environment: GATEWAY_URL (required), TOOL_NAME, MODEL_ID, AWS_REGION, plus AWS credentials.

mod gateway;

use std::process::ExitCode;
use std::sync::Arc;

use aws_credential_types::provider::SharedCredentialsProvider;
use gateway::{Decision, GatewayClient, RefundRequest};
use serde_json::{Value, json};
use strands::tools::FunctionTool;
use strands::{Agent, ToolError};

/// Verified 2026-12-08: the Strands Rust SDK's Bedrock default (`strands` 0.1.0 `models/defaults.rs`
/// and the Rust quickstart, "Claude Sonnet 4.6"). Override with MODEL_ID.
const DEFAULT_MODEL_ID: &str = "global.anthropic.claude-sonnet-4-6";
const DEFAULT_TOOL_NAME: &str = "r048-refunds___issue_refund";
const DEFAULT_REGION: &str = "us-west-2";
const USAGE: &str = "usage: r048-greenlight-agent ask \"TASK\"\n       r048-greenlight-agent call AMOUNT ORDER_ID [APPROVED_BY]";

const SYSTEM_PROMPT: &str = "You are the refund desk agent for a small coffee gear shop. \
Use the issue_refund tool once for each refund the customer asks for. \
Pass approved_by only when the request names the manager who approved it; never invent one. \
If the tool says the refund was denied, tell the customer in one sentence and do not retry. \
Keep every answer to two sentences.";

fn env_or(name: &str, default: &str) -> String {
    std::env::var(name)
        .ok()
        .filter(|v| !v.is_empty())
        .unwrap_or_else(|| default.to_owned())
}

/// Calls the gateway and prints the decision line; shared by `call` and the agent's tool.
async fn refund_and_report(
    client: &GatewayClient,
    request: &RefundRequest,
) -> Result<Decision, gateway::GatewayError> {
    let decision = client.issue_refund(request).await?;
    println!("{}", request.decision_line(client.session_tag(), &decision));
    Ok(decision)
}

fn parse_tool_input(input: &Value) -> Result<RefundRequest, ToolError> {
    let amount = input["amount"]
        .as_f64()
        .ok_or_else(|| ToolError::msg("amount must be a number"))?;
    let order_id = input["order_id"]
        .as_str()
        .filter(|s| !s.trim().is_empty())
        .ok_or_else(|| ToolError::msg("order_id is required"))?
        .to_owned();
    let approved_by = input["approved_by"]
        .as_str()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned);
    Ok(RefundRequest {
        amount,
        order_id,
        approved_by,
    })
}

/// The agent-facing tool. It borrows the task's client through an Arc: one session per task.
fn refund_tool(client: Arc<GatewayClient>) -> FunctionTool {
    FunctionTool::builder(
        "issue_refund",
        "Issue a refund in USD for an order. approved_by is the approving manager, if any.",
    )
    .input_schema(json!({
        "type": "object",
        "properties": {
            "amount": {"type": "number", "description": "Refund amount in USD"},
            "order_id": {"type": "string", "description": "The order to refund"},
            "approved_by": {"type": "string", "description": "Manager who approved the refund"}
        },
        "required": ["amount", "order_id"]
    }))
    .callback(move |input, _context| {
        let client = Arc::clone(&client);
        async move {
            let request = parse_tool_input(&input)?;
            let decision = refund_and_report(&client, &request)
                .await
                .map_err(|e| ToolError::msg(e.to_string()))?;
            Ok(json!({"decision": decision.label(), "detail": decision.detail()}))
        }
    })
}

async fn run(args: &[String]) -> Result<(), String> {
    let url = std::env::var("GATEWAY_URL")
        .map_err(|_| "GATEWAY_URL is not set (./run.sh sets it from the stack outputs)")?;
    let region = env_or("AWS_REGION", DEFAULT_REGION);
    let tool_name = env_or("TOOL_NAME", DEFAULT_TOOL_NAME);
    let config = aws_config::from_env()
        .region(aws_config::Region::new(region.clone()))
        .load()
        .await;
    let credentials: SharedCredentialsProvider = config
        .credentials_provider()
        .ok_or("no AWS credentials provider found; export AWS_PROFILE")?;
    let client = Arc::new(
        GatewayClient::new(url, tool_name, region, credentials).map_err(|e| e.to_string())?,
    );

    match args {
        [mode, amount, order_id, rest @ ..] if mode == "call" && rest.len() <= 1 => {
            let request = RefundRequest {
                amount: amount
                    .parse()
                    .map_err(|_| format!("AMOUNT must be a number, got {amount}"))?,
                order_id: order_id.clone(),
                approved_by: rest.first().cloned().filter(|s| !s.is_empty()),
            };
            refund_and_report(&client, &request)
                .await
                .map(|_| ())
                .map_err(|e| e.to_string())
        }
        [mode, task] if mode == "ask" => {
            let model_id = env_or("MODEL_ID", DEFAULT_MODEL_ID);
            println!(
                "TASK session={} model={model_id} | {task}",
                client.session_tag()
            );
            let mut agent = Agent::builder()
                .model(model_id.as_str())
                .system_prompt(SYSTEM_PROMPT)
                .tools([refund_tool(Arc::clone(&client))])
                .printer(false)
                .build()
                .map_err(|e| e.to_string())?;
            let result = agent
                .invoke(task.as_str())
                .await
                .map_err(|e| e.to_string())?;
            println!("AGENT | {}", result.to_string().trim().replace('\n', " "));
            agent.shutdown().await.map_err(|e| e.to_string())
        }
        _ => Err(USAGE.to_owned()),
    }
}

#[tokio::main]
async fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match run(&args).await {
        Ok(()) => ExitCode::SUCCESS,
        Err(message) => {
            eprintln!("{message}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use aws_credential_types::Credentials;
    use strands::testing::{MockModel, MockTurn};
    use strands::types::{ContentBlock, ToolUseBlock};
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpListener;

    /// A one-request stand-in for the gateway: records the request and denies it.
    async fn deny_once(listener: TcpListener) -> String {
        let (mut socket, _) = listener.accept().await.expect("accept");
        let mut raw = Vec::new();
        let mut buf = [0_u8; 4096];
        loop {
            let n = socket.read(&mut buf).await.expect("read");
            raw.extend_from_slice(&buf[..n]);
            let text = String::from_utf8_lossy(&raw);
            if let Some(end) = text.find("\r\n\r\n") {
                let length = text[..end]
                    .lines()
                    .find_map(|l| {
                        l.to_ascii_lowercase()
                            .strip_prefix("content-length:")
                            .map(|v| v.trim().to_owned())
                    })
                    .and_then(|v| v.parse::<usize>().ok())
                    .unwrap_or(0);
                if raw.len() >= end + 4 + length || n == 0 {
                    break;
                }
            }
        }
        let body = r#"{"jsonrpc":"2.0","id":"x","result":{"content":[{"type":"text","text":"AuthorizeActionException - Tool Execution Denied"}],"isError":true}}"#;
        let response = format!(
            "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
            body.len()
        );
        socket.write_all(response.as_bytes()).await.expect("write");
        String::from_utf8_lossy(&raw).into_owned()
    }

    #[tokio::test]
    async fn agent_tool_call_is_signed_carries_the_session_and_reports_the_deny() {
        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let url = format!("http://{}/mcp", listener.local_addr().expect("addr"));
        let stub = tokio::spawn(deny_once(listener));

        let credentials =
            SharedCredentialsProvider::new(Credentials::for_tests_with_session_token());
        let client = Arc::new(
            GatewayClient::new(url, DEFAULT_TOOL_NAME, "us-west-2", credentials).expect("client"),
        );
        let model = MockModel::new();
        model
            .add_turn(MockTurn::content([ContentBlock::ToolUse(
                ToolUseBlock::new(
                    "issue_refund",
                    "tool-1",
                    json!({"amount": 500, "order_id": "A-500"}),
                ),
            )]))
            .add_turn("That refund was denied.");
        let mut agent = Agent::builder()
            .model(model)
            .tools([refund_tool(Arc::clone(&client))])
            .printer(false)
            .build()
            .expect("agent");
        agent
            .invoke("refund 500 USD on A-500")
            .await
            .expect("invoke");

        let request = stub.await.expect("stub").to_ascii_lowercase();
        assert!(request.contains("authorization: aws4-hmac-sha256"));
        assert!(request.contains("/bedrock-agentcore/aws4_request"));
        assert!(request.contains(&format!(
            "x-amzn-bedrock-agentcore-policy-session-id: {}",
            client.session_id()
        )));
        assert!(request.contains(r#""name":"r048-refunds___issue_refund""#));
        assert!(!request.contains("approved_by"));
        let history = serde_json::to_string(agent.messages()).expect("messages");
        assert!(history.contains("DENIED"));
    }

    #[test]
    fn blank_approval_counts_as_none() {
        let request =
            parse_tool_input(&json!({"amount": 50, "order_id": "A-1", "approved_by": "  "}))
                .expect("valid");
        assert_eq!(request.approved_by, None);
        assert!(parse_tool_input(&json!({"order_id": "A-1"})).is_err());
    }
}
