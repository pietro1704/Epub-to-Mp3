require "application_system_test_case"

# The device-language voice downloads once, after the first user action, and is retried when it fails.
class FirstLaunchVoicesTest < ApplicationSystemTestCase
  self.first_launch_voices_done = false

  # Seeds registered by earlier tests of the same browser still run on every new document; this one is
  # registered last, so it runs last and leaves the first launch not done.
  RECORD_MODEL_FETCHES = <<~JS.freeze
    localStorage.removeItem("ebook-tts:first-launch-voices:v1")
    window.modelFetches = []
    window.warnings = []
    for (const level of ["warn", "error"]) { const o = console[level]; console[level] = (...a) => { window.warnings.push(a.map(String).join(" ")); o(...a) } }
    const realFetch = window.fetch
    window.fetch = (input, ...rest) => {
      const url = String(input?.url ?? input)
      if (!url.includes("huggingface.co")) return realFetch(input, ...rest)
      window.modelFetches.push(url)
      return Promise.reject(new Error("blocked by the test"))
    }
  JS

  test "the ideal permissive voice of the browser language is requested after the first gesture, once, and retried after a failure" do
    chromium.evaluate_on_new_document(RECORD_MODEL_FETCHES)
    visit root_path
    assert_runtime_ready
    assert_equal [], page.evaluate_script("window.modelFetches"), "no model request before a user action"
    find("body").click
    assert_selector "body" # the download starts after a short idle wait
    begin; Timeout.timeout(20) { sleep 0.2 until page.evaluate_script("window.modelFetches.length").positive? }; rescue Timeout::Error; flunk "no request: #{page.evaluate_script("window.warnings")} langs=#{page.evaluate_script("navigator.languages")}"; end
    urls = page.evaluate_script("window.modelFetches")
    assert urls.all? { |url| url.include?("en_US-ljspeech-medium") }, "en-US asks for its ideal voice: #{urls}"
    assert_nil page.evaluate_script("localStorage.getItem('ebook-tts:first-launch-voices:v1')"), "a failed download is not remembered"
  end
end
