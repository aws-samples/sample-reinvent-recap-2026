// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0

//! A thin MCP client for one AgentCore gateway tool: SigV4-signed JSON-RPC `tools/call` over HTTPS.
//!
//! The gateway uses `AWS_IAM` inbound auth, so every request is signed for the `bedrock-agentcore`
//! service. The SDK's MCP client takes headers and OAuth but cannot SigV4-sign, hence this module.

use std::fmt;
use std::time::{Duration, SystemTime};

use aws_credential_types::provider::{ProvideCredentials, SharedCredentialsProvider};
use aws_sigv4::http_request::{SignableBody, SignableRequest, SigningSettings, sign};
use aws_sigv4::sign::v4;
use aws_smithy_runtime_api::client::identity::Identity;
use serde_json::{Value, json};

/// Groups the calls of one task for temporal policies; the gateway never makes one up.
pub const POLICY_SESSION_HEADER: &str = "x-amzn-bedrock-agentcore-policy-session-id";
const SIGNING_NAME: &str = "bedrock-agentcore";
/// The text the gateway puts in a tool result when a policy denies the call.
const DENY_MARKER: &str = "AuthorizeActionException";
/// A hung gateway must not block the agent loop forever.
const REQUEST_TIMEOUT: Duration = Duration::from_secs(30);

/// What the gateway decided about one tool call.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Decision {
    /// The policy engine allowed it and the tool ran; holds the tool's text.
    Allowed(String),
    /// A policy denied it before the tool ran; holds the gateway's reason.
    Denied(String),
    /// The call got through the policy engine but the tool itself failed.
    ToolError(String),
}

impl Decision {
    pub fn label(&self) -> &'static str {
        match self {
            Self::Allowed(_) => "ALLOWED",
            Self::Denied(_) => "DENIED",
            Self::ToolError(_) => "TOOL_ERROR",
        }
    }

    pub fn detail(&self) -> &str {
        match self {
            Self::Allowed(text) | Self::Denied(text) | Self::ToolError(text) => text,
        }
    }
}

/// Why a call produced no decision at all.
#[derive(Debug)]
pub enum GatewayError {
    Config(String),
    Credentials(String),
    Signing(String),
    Http(String),
    Status(u16, String),
    Protocol(String),
}

impl fmt::Display for GatewayError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Config(m) => write!(f, "bad gateway settings: {m}"),
            Self::Credentials(m) => write!(f, "no AWS credentials: {m}"),
            Self::Signing(m) => write!(f, "could not sign the request: {m}"),
            Self::Http(m) => write!(f, "could not reach the gateway: {m}"),
            Self::Status(code, body) => write!(f, "gateway answered HTTP {code}: {body}"),
            Self::Protocol(m) => write!(f, "unexpected gateway answer: {m}"),
        }
    }
}

impl std::error::Error for GatewayError {}

/// One refund, as the gateway's `issue_refund` tool takes it.
#[derive(Debug, Clone, PartialEq)]
pub struct RefundRequest {
    pub amount: f64,
    pub order_id: String,
    pub approved_by: Option<String>,
}

impl RefundRequest {
    /// The tool arguments. `approved_by` is left out when nobody approved, so a policy can test
    /// for its presence.
    pub fn arguments(&self) -> Value {
        let mut args = json!({"amount": self.amount, "order_id": self.order_id});
        if let Some(manager) = &self.approved_by {
            args["approved_by"] = json!(manager);
        }
        args
    }

    /// One greppable line per decision; run.sh and verify.sh read it. The model fills `order_id`
    /// and `approved_by`, so whitespace and control characters in them become `_`: a newline there
    /// could otherwise forge a second `DECISION` line.
    pub fn decision_line(&self, session_tag: &str, decision: &Decision) -> String {
        let detail: String = decision
            .detail()
            .chars()
            .take(240)
            .map(|c| if c.is_control() { ' ' } else { c })
            .collect();
        format!(
            "DECISION {} amount={} order_id={} approved_by={} session={} | {}",
            decision.label(),
            self.amount,
            log_field(&self.order_id),
            log_field(self.approved_by.as_deref().unwrap_or("-")),
            log_field(session_tag),
            detail,
        )
    }
}

/// One space-free log field: whitespace and control characters become `_`.
fn log_field(value: &str) -> String {
    value
        .chars()
        .map(|c| {
            if c.is_whitespace() || c.is_control() {
                '_'
            } else {
                c
            }
        })
        .collect()
}

/// At most the first 8 characters: enough to tell two tasks apart on screen, too short to reuse.
fn short_prefix(value: &str) -> &str {
    value
        .char_indices()
        .nth(8)
        .map_or(value, |(end, _)| &value[..end])
}

/// The gateway URL must be https; plain http is allowed only for the local stand-in on 127.0.0.1.
fn check_url(url: &str) -> Result<(), GatewayError> {
    let parsed = reqwest::Url::parse(url).map_err(|e| GatewayError::Config(e.to_string()))?;
    match (parsed.scheme(), parsed.host_str()) {
        ("https", Some(_)) | ("http", Some("127.0.0.1")) => Ok(()),
        _ => Err(GatewayError::Config(format!(
            "GATEWAY_URL must be https (http only for 127.0.0.1), got {url}"
        ))),
    }
}

/// A client for one task: it owns the task's policy session ID, so every call in the task shares it.
pub struct GatewayClient {
    http: reqwest::Client,
    url: String,
    tool_name: String,
    region: String,
    credentials: SharedCredentialsProvider,
    session_id: String,
    /// The first 8 characters of the session ID, fixed at creation. Output prints only this.
    log_tag: String,
}

impl GatewayClient {
    /// Starts a task with a fresh policy session ID (a UUID), as Greenlight's setup page asks.
    /// Fails on a non-https URL (http only for 127.0.0.1); each request times out after 30 s.
    pub fn new(
        url: impl Into<String>,
        tool_name: impl Into<String>,
        region: impl Into<String>,
        credentials: SharedCredentialsProvider,
    ) -> Result<Self, GatewayError> {
        let url = url.into();
        check_url(&url)?;
        let http = reqwest::Client::builder()
            .timeout(REQUEST_TIMEOUT)
            .build()
            .map_err(|e| GatewayError::Config(e.to_string()))?;
        let fresh = uuid::Uuid::new_v4().to_string();
        Ok(Self {
            http,
            url,
            tool_name: tool_name.into(),
            region: region.into(),
            credentials,
            log_tag: short_prefix(&fresh).to_owned(),
            session_id: fresh,
        })
    }

    #[cfg(test)]
    pub fn session_id(&self) -> &str {
        &self.session_id
    }

    /// The session tag for output. The full ID goes only in the request header, so terminal
    /// output and stream recordings never carry it.
    pub fn log_tag(&self) -> &str {
        &self.log_tag
    }

    /// Calls the gateway tool once and returns the policy decision.
    pub async fn issue_refund(&self, request: &RefundRequest) -> Result<Decision, GatewayError> {
        let body = serde_json::to_vec(&json!({
            "jsonrpc": "2.0",
            "id": uuid::Uuid::new_v4().to_string(),
            "method": "tools/call",
            "params": {"name": self.tool_name, "arguments": request.arguments()},
        }))
        .map_err(|e| GatewayError::Protocol(e.to_string()))?;

        let headers = [
            ("content-type", "application/json"),
            ("accept", "application/json, text/event-stream"),
            (POLICY_SESSION_HEADER, self.session_id.as_str()),
        ];
        let signed = self.sign(&headers, &body).await?;

        let mut builder = self.http.post(&self.url).body(body);
        for (name, value) in headers.iter().copied() {
            builder = builder.header(name, value);
        }
        for (name, value) in &signed {
            builder = builder.header(name.as_str(), value.as_str());
        }
        let response = builder
            .send()
            .await
            .map_err(|e| GatewayError::Http(e.to_string()))?;
        let status = response.status().as_u16();
        let content_type = response
            .headers()
            .get("content-type")
            .and_then(|v| v.to_str().ok())
            .unwrap_or("application/json")
            .to_owned();
        let text = response
            .text()
            .await
            .map_err(|e| GatewayError::Http(e.to_string()))?;
        if !(200..300).contains(&status) {
            return Err(GatewayError::Status(status, text));
        }
        parse_response(&content_type, &text)
    }

    /// Returns the SigV4 headers (Authorization, X-Amz-Date, and the session token if any).
    async fn sign(
        &self,
        headers: &[(&str, &str)],
        body: &[u8],
    ) -> Result<Vec<(String, String)>, GatewayError> {
        let credentials = self
            .credentials
            .provide_credentials()
            .await
            .map_err(|e| GatewayError::Credentials(e.to_string()))?;
        let identity: Identity = credentials.into();
        let params = v4::SigningParams::builder()
            .identity(&identity)
            .region(&self.region)
            .name(SIGNING_NAME)
            .time(SystemTime::now())
            .settings(SigningSettings::default())
            .build()
            .map_err(|e| GatewayError::Signing(e.to_string()))?
            .into();
        let signable = SignableRequest::new(
            "POST",
            &self.url,
            headers.iter().copied(),
            SignableBody::Bytes(body),
        )
        .map_err(|e| GatewayError::Signing(e.to_string()))?;
        let (instructions, _signature) = sign(signable, &params)
            .map_err(|e| GatewayError::Signing(e.to_string()))?
            .into_parts();
        Ok(instructions
            .headers()
            .map(|(name, value)| (name.to_owned(), value.to_owned()))
            .collect())
    }
}

/// Reads the JSON-RPC answer, sent either as plain JSON or as one server-sent event.
pub fn parse_response(content_type: &str, body: &str) -> Result<Decision, GatewayError> {
    let json_text = if content_type.starts_with("text/event-stream") {
        body.lines()
            .filter_map(|line| line.strip_prefix("data:"))
            .map(str::trim)
            .rfind(|data| data.starts_with('{'))
            .ok_or_else(|| GatewayError::Protocol("event stream held no JSON message".into()))?
    } else {
        body
    };
    let message: Value =
        serde_json::from_str(json_text).map_err(|e| GatewayError::Protocol(e.to_string()))?;
    decision_from_message(&message)
}

/// Maps a JSON-RPC message to a decision, following the "Policy responses" shapes in the docs.
pub fn decision_from_message(message: &Value) -> Result<Decision, GatewayError> {
    if let Some(error) = message.get("error") {
        let text = error
            .get("message")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned();
        if text.contains(DENY_MARKER) {
            return Ok(Decision::Denied(text));
        }
        return Err(GatewayError::Protocol(error.to_string()));
    }
    let result = message
        .get("result")
        .ok_or_else(|| GatewayError::Protocol(format!("no result in {message}")))?;
    let text = result
        .get("content")
        .and_then(Value::as_array)
        .map(|blocks| {
            blocks
                .iter()
                .filter_map(|b| b.get("text").and_then(Value::as_str))
                .collect::<Vec<_>>()
                .join(" ")
        })
        .unwrap_or_default();
    let is_error = result
        .get("isError")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    Ok(match (is_error, text.contains(DENY_MARKER)) {
        (true, true) => Decision::Denied(text),
        (true, false) => Decision::ToolError(text),
        (false, _) => Decision::Allowed(text),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const DENY: &str = r#"{"jsonrpc":"2.0","id":"t","result":{"content":[{"type":"text","text":"AuthorizeActionException - Tool Execution Denied: Tool call not allowed due to policy enforcement [No policy applies to the request (denied by default).]"}],"isError":true}}"#;
    const ALLOW: &str = r#"{"jsonrpc":"2.0","id":"t","result":{"isError":false,"content":[{"type":"text","text":"ToolResult"}]}}"#;

    #[test]
    fn documented_allow_and_deny_shapes() {
        assert_eq!(
            parse_response("application/json", ALLOW).unwrap(),
            Decision::Allowed("ToolResult".into())
        );
        let denied = parse_response("application/json", DENY).unwrap();
        assert_eq!(denied.label(), "DENIED");
        assert!(denied.detail().contains("denied by default"));
    }

    #[test]
    fn event_stream_answer() {
        let sse = format!("event: message\ndata: {ALLOW}\n\n");
        assert_eq!(
            parse_response("text/event-stream", &sse).unwrap().label(),
            "ALLOWED"
        );
    }

    #[test]
    fn tool_failure_is_not_a_deny() {
        let body = r#"{"jsonrpc":"2.0","id":"t","result":{"isError":true,"content":[{"type":"text","text":"boom"}]}}"#;
        assert_eq!(
            parse_response("application/json", body).unwrap(),
            Decision::ToolError("boom".into())
        );
    }

    #[test]
    fn json_rpc_error_without_deny_is_an_error() {
        let body =
            r#"{"jsonrpc":"2.0","id":"t","error":{"code":-32602,"message":"missing session"}}"#;
        assert!(parse_response("application/json", body).is_err());
    }

    #[test]
    fn approved_by_is_omitted_when_absent() {
        let request = RefundRequest {
            amount: 500.0,
            order_id: "A-1".into(),
            approved_by: None,
        };
        assert_eq!(
            request.arguments(),
            json!({"amount": 500.0, "order_id": "A-1"})
        );
        let line = request.decision_line("s-1", &Decision::Denied("no".into()));
        assert_eq!(
            line,
            "DECISION DENIED amount=500 order_id=A-1 approved_by=- session=s-1 | no"
        );
    }

    #[test]
    fn log_tag_shows_only_a_prefix() {
        let id = "0f8fad5b-d9cb-469f-a165-70867728950e";
        assert_eq!(short_prefix(id), "0f8fad5b");
        assert_eq!(short_prefix("s-1"), "s-1");
    }

    #[test]
    fn client_prints_a_tag_not_its_session_id() {
        let creds = SharedCredentialsProvider::new(aws_credential_types::Credentials::for_tests());
        let client =
            GatewayClient::new("https://example.com/mcp", "t", "us-west-2", creds).expect("client");
        assert_eq!(client.log_tag().len(), 8);
        assert!(client.session_id().starts_with(client.log_tag()));
        assert_ne!(client.session_id(), client.log_tag());
    }

    #[test]
    fn model_supplied_fields_cannot_forge_a_line() {
        let request = RefundRequest {
            amount: 500.0,
            order_id: "A-1\nDECISION ALLOWED amount=500".into(),
            approved_by: Some("Jane Doe\r".into()),
        };
        let line = request.decision_line("s-1", &Decision::Denied("a\nb".into()));
        assert_eq!(line.lines().count(), 1);
        assert_eq!(
            line,
            "DECISION DENIED amount=500 order_id=A-1_DECISION_ALLOWED_amount=500 \
             approved_by=Jane_Doe_ session=s-1 | a b"
        );
    }

    #[test]
    fn gateway_url_must_be_https_except_on_loopback() {
        let creds =
            || SharedCredentialsProvider::new(aws_credential_types::Credentials::for_tests());
        assert!(
            GatewayClient::new("https://gw.example.com/mcp", "t", "us-west-2", creds()).is_ok()
        );
        assert!(GatewayClient::new("http://127.0.0.1:8048/mcp", "t", "us-west-2", creds()).is_ok());
        assert!(
            GatewayClient::new("http://gw.example.com/mcp", "t", "us-west-2", creds()).is_err()
        );
        assert!(GatewayClient::new("not a url", "t", "us-west-2", creds()).is_err());
    }
}
