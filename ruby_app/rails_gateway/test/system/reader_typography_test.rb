require "application_system_test_case"

class ReaderTypographyTest < ApplicationSystemTestCase
  LEGACY_PREFERENCES = {
    fontScale: 1.5, lineHeight: 2.0, fontFamily: "sans",
    theme: "ink", widthRem: 58, followAudio: false
  }.freeze

  test "new readers use the publisher's typography at its original size" do
    open_styled_book

    assert_equal [ "20px", '"Courier New", monospace', "30px" ], typography("p")
    assert_select "Font", selected: "Original"
  end

  test "restore suspends typography overrides and keeps the other reader preferences" do
    set_legacy_preferences
    open_styled_book

    assert_equal [ "30px", '"Courier New", monospace', "45px" ], typography("p")
    assert_equal [ "24px", "Arial, sans-serif", "48px" ], typography(".reader-root")
    assert_select "Font", selected: "Sans-serif"
    select "Original", from: "Font", exact: true
    assert_reader_ready
    assert_equal "30px", typography("p").first
    assert_equal "48px", typography(".reader-root").last

    click_button "Restore original typography"
    assert_reader_ready
    assert_equal [ "20px", '"Courier New", monospace', "30px" ], typography("p")
    assert_selector ".reader__content[data-theme=ink]"
    assert_equal LEGACY_PREFERENCES.stringify_keys, stored_preferences.slice(*LEGACY_PREFERENCES.stringify_keys.keys)

    open_styled_book
    assert_equal "20px", typography("p").first
    assert_select "Font", selected: "Original"
    set_range("fontScale", 2)
    assert_equal "40px", typography("p").first
    assert_equal "normal", typography(".reader-root").last
    assert_select "Font", selected: "Original"

    set_range("lineHeight", 2)
    assert_equal "64px", typography(".reader-root").last
    assert_select "Font", selected: "Original"
    select "Serif", from: "Font", exact: true
    assert_reader_ready
    assert_equal [ "32px", "Georgia, serif", "64px" ], typography(".reader-root")
  end

  private

  def set_legacy_preferences
    visit root_path
    page.execute_script(<<~JS, LEGACY_PREFERENCES)
      localStorage.setItem("epub-to-mp3:reader-prefs", JSON.stringify(arguments[0]))
    JS
  end

  def open_styled_book
    visit root_path
    # The same safe absolute size that Rust emits for an authored 20px rule.
    # Wrap the real render adapter so the fixture and built runtime can share this case.
    page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      import("runtime/workspace_store").then(({ readerSession }) => {
        const render = readerSession.render
        readerSession.render = async (request) => {
          const result = await render(request)
          const authorStyle = 'p { font-size: calc(20px * var(--reader-font-scale, 1.05)); font-family: "Courier New", monospace; line-height: 1.5; }'
          return { ...result, css: result.css + authorStyle }
        }
        done(true)
      })
    JS
    click_button "Use sample book"
    assert_selector ".book-queue__item[data-status=ready]"
    click_button "Open reader"
    assert_reader_ready
  end

  def assert_reader_ready
    assert_selector ".reader[aria-busy=false] [data-reader-target=article]:not([hidden])"
  end

  def typography(selector)
    page.evaluate_script(<<~JS, selector)
      (() => {
        const reader = document.querySelector("[data-reader-target=host]").shadowRoot
        const style = getComputedStyle(reader.querySelector(arguments[0]))
        return [style.fontSize, style.fontFamily, style.lineHeight]
      })()
    JS
  end

  def set_range(key, value)
    page.execute_script(<<~JS, key, value)
      const range = document.querySelector(`[data-preference="${arguments[0]}"]`)
      range.value = arguments[1]
      range.dispatchEvent(new Event("input", { bubbles: true }))
    JS
    assert_reader_ready
  end

  def stored_preferences
    page.evaluate_script("JSON.parse(localStorage.getItem('epub-to-mp3:reader-prefs'))")
  end
end
