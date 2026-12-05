//! Host and Origin validation for the HTTP compatibility API.
//!
//! The server has no accounts, so the network edge is its only guard. A page on
//! another site can reach a loopback server through DNS rebinding: the browser
//! resolves the attacker's name to 127.0.0.1 and then treats the server as the
//! attacker's own origin. The `Host` header still carries the attacker's name,
//! so refusing every name the operator did not configure closes that path.
//! `Origin` is checked for state-changing methods as defence in depth.
use axum::extract::{Request, State};
use axum::http::{header, Method, StatusCode};
use axum::middleware::Next;
use axum::response::{IntoResponse, Response};
use axum::Json;
use std::net::{IpAddr, SocketAddr};
use std::sync::Arc;

/// Comma-separated host names (ports ignored) accepted besides the loopback names
/// and the bind address, for example a Docker service name or a LAN name.
pub(super) const ALLOWED_HOSTS_VARIABLE: &str = "CONVERTER_ALLOWED_HOSTS";

#[derive(Debug, Clone)]
pub(super) struct RequestGuard {
    hosts: Vec<String>,
    /// A wildcard bind is reached by whatever address the machine has. An IP
    /// literal cannot be a rebinding name, so those stay accepted there.
    any_ip_literal: bool,
}

impl RequestGuard {
    /// Loopback names only: the default for a loopback bind and for tests.
    pub(super) fn loopback() -> Self {
        Self {
            hosts: ["localhost", "127.0.0.1", "::1"]
                .map(str::to_owned)
                .to_vec(),
            any_ip_literal: false,
        }
    }

    /// Loopback names, the bind address and the operator's extra names.
    pub(super) fn for_bind(bind: SocketAddr, extra_hosts: Option<&str>) -> Self {
        let mut guard = Self::loopback();
        if bind.ip().is_unspecified() {
            guard.any_ip_literal = true;
        } else {
            guard.hosts.push(bind.ip().to_string());
        }
        for entry in extra_hosts.unwrap_or_default().split(',') {
            if let Some(host) = host_of(entry.trim()) {
                guard.hosts.push(host);
            }
        }
        guard
    }

    pub(super) fn allows(&self, authority: &str) -> bool {
        let Some(host) = host_of(authority) else {
            return false;
        };
        self.hosts.contains(&host) || (self.any_ip_literal && host.parse::<IpAddr>().is_ok())
    }
}

/// Lower-case host of a `host[:port]` authority, without IPv6 brackets.
fn host_of(authority: &str) -> Option<String> {
    let authority = authority.trim();
    let host = if let Some(rest) = authority.strip_prefix('[') {
        rest.split(']').next()?
    } else if authority.matches(':').count() > 1 {
        authority // a bare IPv6 literal
    } else {
        authority.split(':').next()?
    };
    (!host.is_empty()).then(|| host.to_ascii_lowercase())
}

/// Authority of an `Origin` value; `null` and anything without a scheme is refused.
fn origin_authority(origin: &str) -> Option<&str> {
    let (scheme, rest) = origin.split_once("://")?;
    if !matches!(scheme, "http" | "https") {
        return None;
    }
    Some(rest.split('/').next().unwrap_or(rest))
}

fn refusal(status: StatusCode, detail: String) -> Response {
    (status, Json(serde_json::json!({ "detail": detail }))).into_response()
}

pub(super) async fn enforce(
    State(guard): State<Arc<RequestGuard>>,
    request: Request,
    next: Next,
) -> Response {
    let headers = request.headers();
    // HTTP/1.0 clients may omit Host; a browser never does, so rebinding cannot.
    if let Some(host) = headers.get(header::HOST) {
        if !host.to_str().is_ok_and(|value| guard.allows(value)) {
            return refusal(
                StatusCode::MISDIRECTED_REQUEST,
                format!(
                    "Host {host:?} is not allowed. Add the name to {ALLOWED_HOSTS_VARIABLE} to serve it."
                ),
            );
        }
    }
    let reads_only = matches!(
        *request.method(),
        Method::GET | Method::HEAD | Method::OPTIONS
    );
    if !reads_only {
        // Clients without a browser (the CLI, the Rails gateway) send no Origin.
        if let Some(origin) = headers.get(header::ORIGIN) {
            let allowed = origin
                .to_str()
                .ok()
                .and_then(origin_authority)
                .is_some_and(|authority| guard.allows(authority));
            if !allowed {
                return refusal(
                    StatusCode::FORBIDDEN,
                    format!("Origin {origin:?} is not allowed to change server state."),
                );
            }
        }
    }
    next.run(request).await
}
