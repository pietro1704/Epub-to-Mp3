use super::*;
use crate::http_request_guard::RequestGuard;

fn get(path: &str, host: &str) -> String {
    format!("GET {path} HTTP/1.1\r\nHost: {host}\r\nConnection: close\r\n\r\n")
}

fn post(origin: Option<&str>) -> String {
    let origin = origin.map_or(String::new(), |value| format!("Origin: {value}\r\n"));
    format!(
        "POST /api/convert HTTP/1.1\r\nHost: localhost:8000\r\n{origin}Content-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{{}}"
    )
}

async fn status_line(request: String) -> String {
    let root = TestRoot::new();
    let response = http_fixture_request(root.state().config, request.as_bytes()).await;
    response.lines().next().unwrap_or_default().to_owned()
}

#[tokio::test]
async fn a_rebound_host_name_is_refused_before_any_route_runs() {
    let line = status_line(get("/api/jobs/recent", "attacker.example:8000")).await;
    assert!(line.contains("421"), "{line}");
}

#[tokio::test]
async fn loopback_host_names_keep_working() {
    for host in [
        "localhost",
        "localhost:8000",
        "127.0.0.1:8000",
        "[::1]:8000",
        "LOCALHOST",
    ] {
        let line = status_line(get("/api/health", host)).await;
        assert!(line.contains("200"), "{host}: {line}");
    }
}

#[tokio::test]
async fn a_cross_site_origin_cannot_change_server_state() {
    for origin in [
        "http://attacker.example",
        "null",
        "https://localhost.attacker.example",
    ] {
        let line = status_line(post(Some(origin))).await;
        assert!(line.contains("403"), "{origin}: {line}");
    }
}

#[tokio::test]
async fn local_and_origin_less_clients_still_reach_state_changing_routes() {
    // The Rails gateway and the CLI send no Origin; a local dev page sends its own.
    for origin in [
        None,
        Some("http://localhost:5173"),
        Some("http://127.0.0.1:3000"),
    ] {
        let line = status_line(post(origin)).await;
        assert!(
            !line.contains("403") && !line.contains("421"),
            "{origin:?}: {line}"
        );
    }
}

#[test]
fn configured_names_and_the_bind_address_extend_the_allow_list() {
    let bind = "192.168.1.20:8000".parse().unwrap();
    let guard = RequestGuard::for_bind(bind, Some("converter, Books.Example:443 ,"));
    for allowed in [
        "converter:8000",
        "books.example",
        "192.168.1.20:8000",
        "localhost",
    ] {
        assert!(guard.allows(allowed), "{allowed}");
    }
    for refused in ["attacker.example", "192.168.1.21", ""] {
        assert!(!guard.allows(refused), "{refused}");
    }
}

#[test]
fn a_wildcard_bind_accepts_ip_literals_but_never_unconfigured_names() {
    let guard = RequestGuard::for_bind("0.0.0.0:8000".parse().unwrap(), None);
    assert!(guard.allows("10.0.0.5:8000") && guard.allows("[fe80::1]:8000"));
    assert!(!guard.allows("attacker.example"));
}
