require "test_helper"

class NetworkPolicyTest < ActiveSupport::TestCase
  def policy(environment = {}) = DeploymentPolicy::NetworkPolicy.new(environment)

  def request_to(host, path, scheme: "https")
    Rack::MockRequest.env_for("#{scheme}://#{host}#{path}", "HTTP_HOST" => host)
  end

  def ok_app = ->(_env) { [ 200, { "content-type" => "text/plain" }, [ "ok" ] ] }

  def host_guard(policy)
    ActionDispatch::HostAuthorization.new(
      ok_app, policy.hosts, exclude: ->(request) { policy.health_path?(request) }
    )
  end

  test "an unconfigured deployment answers loopback names only" do
    guard = host_guard(policy)

    assert_equal 200, guard.call(request_to("localhost:7860", "/")).first
    assert_equal 200, guard.call(request_to("127.0.0.1:7860", "/")).first
    assert_equal 200, guard.call(request_to("[::1]:7860", "/")).first
    assert_equal 403, guard.call(request_to("attacker.example", "/")).first
  end

  test "the Space host and configured names are allowed and nothing else" do
    guard = host_guard(policy("SPACE_HOST" => "Owner-App.hf.space", "RAILS_ALLOWED_HOSTS" => "books.example, .cdn.example"))

    assert_equal 200, guard.call(request_to("owner-app.hf.space", "/")).first
    assert_equal 200, guard.call(request_to("books.example", "/")).first
    assert_equal 200, guard.call(request_to("a.cdn.example", "/")).first
    assert_equal 403, guard.call(request_to("evil.example", "/")).first
  end

  test "health probes answer under any Host" do
    guard = host_guard(policy)

    %w[/up /api/health /health].each do |path|
      assert_equal 200, guard.call(request_to("10.1.2.3:7860", path)).first, path
    end
  end

  test "TLS is assumed on a Space and off for a local container" do
    assert policy("SPACE_HOST" => "owner-app.hf.space").tls?
    refute policy.tls?
  end

  test "RAILS_FORCE_SSL overrides the default in both directions" do
    assert policy("RAILS_FORCE_SSL" => "1").tls?
    assert policy("RAILS_FORCE_SSL" => "TRUE").tls?
    refute policy("SPACE_HOST" => "owner-app.hf.space", "RAILS_FORCE_SSL" => "0").tls?
    assert policy("SPACE_HOST" => "owner-app.hf.space", "RAILS_FORCE_SSL" => "garbage").tls?
  end

  test "plain HTTP is redirected to HTTPS except on health probes when TLS is on" do
    tls = policy("SPACE_HOST" => "owner-app.hf.space")
    ssl = ActionDispatch::SSL.new(
      ok_app, redirect: { exclude: ->(request) { tls.health_path?(request) } }
    )

    assert_equal 301, ssl.call(request_to("owner-app.hf.space", "/", scheme: "http")).first
    assert_equal 200, ssl.call(request_to("127.0.0.1:7860", "/up", scheme: "http")).first
  end
end
