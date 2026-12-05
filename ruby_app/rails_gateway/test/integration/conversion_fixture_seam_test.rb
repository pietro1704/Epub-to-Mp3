require "test_helper"
require "open3"

# The conversion fixture synthesis is a test-environment seam only: the page
# names it in the test environment and never outside it, and the module is
# not on the asset paths of any other environment.
class ConversionFixtureSeamTest < ActionDispatch::IntegrationTest
  FIXTURE_META = 'meta[name="conversion-test-fixture"]'.freeze

  test "the test page names the fixture module, which is served as JavaScript" do
    get root_path

    fixture = css_select(FIXTURE_META).first
    assert fixture, "the test page must name the conversion fixture"
    get fixture["content"]
    assert_response :success
    assert_match %r{\A(text|application)/javascript}, response.media_type
    assert_includes response.body, "export const synthesis"
  end

  test "outside the test environment the page does not reference the fixture" do
    body = production_page_body

    assert_empty Nokogiri::HTML(body).css(FIXTURE_META)
    assert_not_includes body, "conversion_fixture"
    assert_equal "test", ActionCable.server.config.cable.fetch("adapter")
  end

  test "only the test environment adds the fixture directory to the asset paths" do
    fixture_directory = "test/javascript"
    environments = Rails.root.glob("config/environments/*.rb").to_h { |path| [ path.basename(".rb").to_s, path.read ] }

    assert_includes environments.fetch("test"), fixture_directory
    environments.except("test").each do |name, source|
      assert_not_includes source, fixture_directory, "#{name} must not serve test-only page modules"
    end
    assert_not_includes Rails.root.join("config/initializers/assets.rb").read, fixture_directory if Rails.root.join("config/initializers/assets.rb").exist?
  end

  private

  def production_page_body
    # Rails resolves some initializers on the first request. Boot production
    # separately so Action Cable and other singletons in this worker stay in test.
    environment = {
      "RAILS_ENV" => "production",
      "RAILS_LOG_LEVEL" => "error",
      "SECRET_KEY_BASE" => "conversion-fixture-test-only-secret-key-base",
      "RAILS_MASTER_KEY" => nil,
      "DATABASE_URL" => nil,
      "RUST_CONVERTER_URL" => nil,
      "REAL_BROWSER_MODEL" => nil
    }
    body, diagnostics, status = Open3.capture3(environment, RbConfig.ruby, "-e", <<~'RUBY', chdir: Rails.root)
      require "rack/mock"
      require File.expand_path("config/environment")

      abort "Expected production boot, got #{Rails.env}" unless Rails.env.production?
      response = Rack::MockRequest.new(Rails.application).get("/", "HTTP_HOST" => "localhost")
      abort "Expected HTTP 200, got #{response.status}" unless response.status == 200
      print response.body
    RUBY
    assert status.success?, -> { "Production request failed (#{status}):\n#{body}\n#{diagnostics}" }
    body
  end
end
