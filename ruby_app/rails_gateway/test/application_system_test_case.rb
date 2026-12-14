require "test_helper"
require "capybara/cuprite"

# A real headless Chromium driven over the DevTools protocol. BROWSER_PATH
# selects the binary when it is not at a standard location.
Capybara.register_driver(:headless_chromium) do |app|
  browser_options = ENV["CI"] ? { "no-sandbox" => nil } : {}
  Capybara::Cuprite::Driver.new(app, headless: true, window_size: [ 1280, 900 ], process_timeout: 30, timeout: 20,
    browser_options: browser_options)
end
# Headless Chromium hides scrollbars by default; layout that depends on the width a
# window's scrollbar takes needs them back.
Capybara.register_driver(:headless_chromium_with_scrollbars) do |app|
  flags = Ferrum::Browser::Options::Chrome::DEFAULT_OPTIONS.except("hide-scrollbars")
  flags = flags.merge("no-sandbox" => nil) if ENV["CI"]
  Capybara::Cuprite::Driver.new(app, headless: true, window_size: [ 1280, 900 ], process_timeout: 30, timeout: 20,
    ignore_default_browser_options: true, browser_options: flags)
end
Capybara.default_max_wait_time = 10
# Controls are found by their accessible name, including aria-label.
Capybara.enable_aria_label = true

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :headless_chromium

  RECORD_POLICY_VIOLATIONS = <<~JS.freeze
    window.policyViolations = []
    document.addEventListener("securitypolicyviolation", (event) => {
      window.policyViolations.push(`${event.effectiveDirective} ${event.blockedURI}`)
    })
  JS

  # The first-launch voice download (runtime/first_launch_voices.js) has its own test; every other
  # system test starts with it already done, so no test contacts a model host by accident.
  FIRST_LAUNCH_DONE = <<~JS.freeze
    localStorage.setItem("ebook-tts:first-launch-voices:v1", JSON.stringify(["en_US-ljspeech-medium", "pt_BR-faber-medium"]))
  JS

  class_attribute :first_launch_voices_done, default: true

  setup do
    chromium.evaluate_on_new_document(FIRST_LAUNCH_DONE) if first_launch_voices_done
    # Capture violations of the enforced policy for the entire page lifetime.
    chromium.evaluate_on_new_document(RECORD_POLICY_VIOLATIONS)
    prefer_language("en-US")
  end

  # Automatic locale comes from Accept-Language, which defaults to the host's.
  def prefer_language(language)
    chromium.headers.set("Accept-Language" => language)
  end

  def chromium = page.driver.browser

  def emulate_color_scheme(scheme)
    chromium.page.command("Emulation.setEmulatedMedia", features: [ { name: "prefers-color-scheme", value: scheme } ])
  end

  def assert_runtime_ready
    assert_selector "[data-controller~='converter-runtime'][data-converter-runtime-state-value='ready'][aria-busy='false']"
  end
end
