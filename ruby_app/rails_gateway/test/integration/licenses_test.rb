require "test_helper"

# The browser runtime serves eSpeak NG (GPL-3.0-or-later) compiled to WebAssembly
# as piper_phonemize.wasm. Anyone receiving it must also receive the license text
# and a source offer, so /licenses is a published part of the web build.
class LicensesTest < ActionDispatch::IntegrationTest
  NOTICE_FILES = %w[
    GPL-3.0.txt
    THIRD-PARTY-NOTICES.txt
    onnxruntime-web-MIT.txt
    tesseract.js-Apache-2.0.txt
    pdf.js-Apache-2.0.txt
  ].freeze

  test "serves an index that names eSpeak NG, its license and where its source is" do
    get "/licenses/"

    assert_response :success
    assert_includes response.body, "eSpeak NG"
    assert_includes response.body, "GPL-3.0-or-later"
    assert_includes response.body, "piper_phonemize.wasm"
    assert_includes response.body, "https://github.com/rhasspy/espeak-ng"
    assert_includes response.body, "https://github.com/wide-video/piper-phonemize"
    assert_includes response.body, "https://github.com/diffusion-studio/piper-wasm"
    NOTICE_FILES.each { |name| assert_includes response.body, %(href="#{name}"), "index does not link #{name}" }
  end

  test "serves every notice file the index links, as plain text" do
    NOTICE_FILES.each do |name|
      get "/licenses/#{name}"

      assert_response :success, name
      assert_equal "text/plain", response.media_type, name
      assert_predicate response.body.bytesize, :positive?, name
    end
  end

  test "ships the complete GPL text identical to the one kept with the native notices" do
    get "/licenses/GPL-3.0.txt"

    native = Rails.root.join("../../native/licenses/espeak-ng-GPL-3.0.txt")
    assert_equal native.binread, response.body.b
    assert_includes response.body, "GNU GENERAL PUBLIC LICENSE"
  end

  test "names every runtime library the web build serves" do
    get "/licenses/THIRD-PARTY-NOTICES.txt"

    [ "onnxruntime-web", "tesseract.js", "tesseract.js-core", "pdf.js", "@diffusionstudio/piper-wasm", "espeak-ng-data" ].each do |library|
      assert_includes response.body, library
    end
  end
end
