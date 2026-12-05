require "test_helper"
require "open3"

# The policy is only worth something if production.rb applies it, so boot the
# production configuration in a subprocess and read what Rails ended up with.
class ProductionNetworkConfigTest < ActiveSupport::TestCase
  PROBE = <<~RUBY
    require "json"
    config = Rails.application.config
    puts JSON.generate(
      hosts: config.hosts.map(&:to_s),
      force_ssl: config.force_ssl,
      assume_ssl: config.assume_ssl,
      host_authorization_excludes_health: config.host_authorization[:exclude].call(Struct.new(:path).new("/up"))
    )
  RUBY

  def production_config(environment)
    base = { "RAILS_ENV" => "production", "SECRET_KEY_BASE" => "x" * 64, "SPACE_HOST" => nil,
             "RAILS_ALLOWED_HOSTS" => nil, "RAILS_FORCE_SSL" => nil, "CI" => nil }
    output, status = Open3.capture2e(base.merge(environment), "bin/rails", "runner", PROBE, chdir: Rails.root.to_s)
    assert status.success?, output
    JSON.parse(output.lines.reverse.find { |line| line.start_with?("{") })
  end

  test "production without configuration protects against rebinding and keeps local containers on HTTP" do
    config = production_config({})

    assert_includes config["hosts"], "localhost"
    refute_includes config["hosts"], "evil.example"
    assert_equal false, config["force_ssl"]
    assert_equal false, config["assume_ssl"]
    assert config["host_authorization_excludes_health"]
  end

  test "production on a Space allows its host and assumes TLS" do
    config = production_config("SPACE_HOST" => "owner-app.hf.space")

    assert_includes config["hosts"], "owner-app.hf.space"
    assert_equal true, config["force_ssl"]
    assert_equal true, config["assume_ssl"]
  end
end
