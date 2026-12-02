require "application_system_test_case"
require "tmpdir"

class ReaderSystemTest < ApplicationSystemTestCase
  # The first PDF of a run also loads pdf.js and its worker, and tests run in random order.
  FIRST_PDF_WAIT = 15

  CONTRACT = JSON.parse(Rails.root.join("test/fixtures/reader_contract.json").read).freeze

  teardown do
    Array(@pdf_fixture_directories).each { |directory| FileUtils.remove_entry(directory) }
  end

  test "a queued sample opens inline and moves into a modal without replacing its content" do
    visit root_path
    click_button "Use sample book"
    assert_selector ".book-queue__item[data-status=ready]"
    click_button "Open reader"
    assert_reader_ready
    assert_selector "[data-reader-target=title]", text: "Test Multi Feature Book"
    assert_includes reader_text, "experimento"
    # P-44: the open is recorded as a reader-open journey in the React vocabulary.
    evidence = JSON.parse(page.evaluate_async_script(<<~JS))
      const done = arguments[0]
      import("runtime/latency_observation").then(({ latencyObservations, serializeLatencyEvidence }) =>
        done(serializeLatencyEvidence(latencyObservations.snapshot())))
    JS
    assert_equal 1, evidence["schemaVersion"]
    assert_equal [ %w[reader_open open_requested readable_content controls_usable] ],
      evidence["observations"].map { |observation| [ observation["kind"], *observation["records"].map { |record| record["transition"] } ] }
    page.execute_script("window.originalReaderHost = document.querySelector('[data-reader-target=host]')")
    within(".reader") { click_button "Open popup" }
    assert_selector "dialog[open] .reader__content"
    assert page.evaluate_script("document.querySelector('[data-reader-target=host]') === window.originalReaderHost")
    find("dialog").send_keys(:escape)
    assert_no_selector "dialog[open]"
    assert_selector "[data-reader-target=inline] .reader__content"
    assert page.evaluate_script("document.querySelector('[data-reader-target=host]') === window.originalReaderHost")
    all(".reader__chapters button").last.click
    assert_reader_ready
    assert_includes reader_text, "letter"
  end

  test "page buttons, keyboard and search navigate the mappings supplied by the runtime" do
    open_contract_book
    assert page.evaluate_script("document.activeElement.matches('[data-reader-target=article]')")
    page.save_screenshot(Rails.root.join("tmp/screenshots/reader-slice3-contract.png"), full: true)
    assert_includes reader_text, "Olá 😀 café & needle."
    click_button "Next page"
    assert_includes reader_text, "Second needle"
    find("[data-reader-target=article]").send_keys(:right)
    assert_includes reader_text, "narrated words"
    find("[data-reader-target=article]").send_keys(:left)
    assert_includes reader_text, "Second needle"

    fill_in "Search in full text…", with: "needle"
    assert_selector "[data-reader-target=matches]", text: "Match 1 of 2"
    assert_includes reader_text, "Olá 😀 café & needle."
    click_button "Next match"
    assert_selector "[data-reader-target=matches]", text: "Match 2 of 2"
    assert_includes reader_text, "Second needle"
    click_button "Previous match"
    assert_includes reader_text, "Olá 😀 café & needle."

    fill_in "Search in full text…", with: "café"
    assert_selector "[data-reader-target=matches]", text: "Match 1 of 1"
    assert_equal "café", shadow_value("querySelector('[data-reader-search]').textContent")
    projection = page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      import("runtime/workspace_store").then(({readerSession}) => done(readerSession.state.result))
    JS
    assert_includes projection.fetch("text"), "First chapter\nOlá 😀 café"
    assert_equal({ "start" => 21, "end" => 25, "pageIndex" => 0 }, projection.fetch("searchMatches").first)
    fill_in "Search in full text…", with: "chapterOlá"
    assert_selector "[data-reader-target=matches]", text: "Match 0 of 0"
    fill_in "Search in full text…", with: "missing"
    assert_selector "[data-reader-target=matches]", text: "Match 0 of 0"
    assert_button "Next match", disabled: true
    assert_button "Previous match", disabled: true
  end

  test "source structure is readable and hostile markup cannot execute or load remote resources" do
    requests = []
    chromium.page.on("Network.requestWillBeSent") { |event| requests << event.fetch("request").fetch("url") }
    open_contract_book
    assert_equal "First chapter", shadow_value("querySelector('h1').textContent")
    assert_equal "café", shadow_value("querySelector('em').textContent")
    assert_equal "Value", shadow_value("querySelector('table td').textContent")
    assert shadow_value("querySelector('img[src^=\"data:image/png\"]') !== null")
    assert_nil shadow_value("querySelector('script, iframe, [onclick], [onerror], [src^=\"http\"], [href^=\"javascript:\"]')")
    assert_nil page.evaluate_script("window.readerExecuted")
    assert requests.none? { |url| url.include?("reader-tracker.invalid") }, requests.inspect
    assert_equal "_blank", shadow_value("querySelector('a[href=\"https://example.org/\"]').target")
    assert_includes shadow_value("querySelector('a[href=\"https://example.org/\"]').rel"), "noreferrer"
    page.execute_script("document.querySelector('[data-reader-target=host]').shadowRoot.querySelector('a[data-reader-chapter]').click()")
    within("[data-reader-target=linkPreview]") do
      assert_text "Arrival"
      click_button "Go to position"
    end
    assert_selector "[data-reader-target=chapterName]", text: "Second chapter"
    assert_includes reader_text, "Arrival 😀."
    assert_empty page.evaluate_script("window.policyViolations")
  end

  test "the reader text grows to 3 rem for low vision and keeps that size" do
    open_contract_book
    page.execute_script(<<~JS)
      const input = document.querySelector('[data-preference=fontScale]')
      input.value = "3"
      input.dispatchEvent(new Event("input", {bubbles: true}))
    JS
    assert_reader_ready
    size = "getComputedStyle(document.querySelector('[data-reader-target=host]').shadowRoot.querySelector('.reader-root')).fontSize"
    assert_equal "48px", page.evaluate_script(size)
    assert_equal 3, page.evaluate_script("JSON.parse(localStorage.getItem('epub-to-mp3:reader-prefs')).fontScale")
  end

  test "EPUB margins are symmetric and persist without losing the reading passage" do
    open_contract_book
    click_button "Next page"
    margins = <<~JS
      const style = getComputedStyle(document.querySelector(".reader__article"))
      return [style.paddingLeft, style.paddingRight]
    JS
    assert_equal [ "16px", "16px" ], page.evaluate_script("(function() { #{margins} })()")
    page.execute_script(<<~JS)
      const input = document.querySelector('[data-preference=marginPx]')
      input.value = "40"
      input.dispatchEvent(new Event("input", { bubbles: true }))
    JS
    assert_reader_ready
    assert_equal [ "40px", "40px" ], page.evaluate_script("(function() { #{margins} })()")
    assert_includes reader_text, "Second needle"

    open_contract_book
    assert_equal [ "40px", "40px" ], page.evaluate_script("(function() { #{margins} })()")
  end

  test "reader preferences persist across reload and locale changes keep the selected book and chapter" do
    open_contract_book
    within(".reader") do
      select "Ink", from: "Reader theme"
      select "Sans-serif", from: "Font", exact: true
      uncheck "Follow audio"
    end
    page.execute_script(<<~JS)
      const input = document.querySelector('[data-preference=fontScale]')
      input.value = "1.2"
      input.dispatchEvent(new Event("input", {bubbles: true}))
    JS
    assert_reader_ready
    assert_selector ".reader__content[data-theme=ink]"
    assert_equal "1.2", page.evaluate_script("document.querySelector('[data-reader-target=host]').style.getPropertyValue('--reader-font-scale')")
    click_button "Second chapter"
    within("form[aria-label='Language']") { click_button "Portuguese" }
    assert_selector "html[lang='pt-BR']"
    assert_selector "[data-reader-target=chapterName]", text: "Second chapter"
    assert_selector ".reader__content[data-theme=ink]"
    assert_button "Abrir em popup"
    assert_empty page.evaluate_script("window.policyViolations")
    preferences = page.evaluate_script("JSON.parse(localStorage.getItem('epub-to-mp3:reader-prefs'))")
    assert_equal({ "theme" => "ink", "fontFamily" => "sans", "fontScale" => 1.2, "followAudio" => false }, preferences.slice("theme", "fontFamily", "fontScale", "followAudio"))

    visit root_path
    click_button "Usar livro de exemplo"
    assert_selector ".book-queue__item[data-status=ready]"
    click_button "Abrir leitor"
    assert_reader_ready
    assert_selector ".reader__content[data-theme=ink]"
    assert_select "Fonte", selected: "Sem serifa"
    assert_unchecked_field "Seguir áudio"
  end

  test "loading failure offers retry and a removed book invalidates pending reader work" do
    visit root_path
    click_button "Use sample book"
    assert_selector ".book-queue__item[data-status=ready]"
    page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      import("runtime/workspace_store").then(({readerSession}) => {
        const inspect = readerSession.inspect
        readerSession.inspect = async () => { throw new Error("Fixture read failure") }
        window.restoreReaderInspection = () => { readerSession.inspect = inspect }
        done(true)
      })
    JS
    click_button "Open reader"
    assert_selector ".reader [role=alert]", text: "Could not load the book text."
    page.execute_script("window.restoreReaderInspection()")
    click_button "Retry loading"
    assert_reader_ready
    page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      import("runtime/workspace_store").then(({readerSession}) => {
        const inspect = readerSession.inspect
        readerSession.inspect = (file) => new Promise((resolve) => { window.finishReaderInspection = async () => resolve(await inspect(file)) })
        done(true)
      })
    JS
    click_button "Open reader"
    assert_selector ".reader [data-reader-target=loading]", text: "Loading EPUB text…"
    within(".book-queue__item") { click_button "Remove" }
    page.execute_script("window.finishReaderInspection()")
    assert_no_selector ".reader:not([hidden])"
    assert_no_selector ".book-queue__item"
  end

  test "playback mappings highlight the active segment and respect manual chapter selection" do
    open_contract_book
    send_playback("1", "narrated words")
    assert_equal "narrated words", shadow_value("querySelector('[data-reader-audio]').textContent")
    assert_includes reader_text, "Final narrated words"
    click_button "Second chapter"
    assert_selector "[data-reader-target=follow]", text: "Manual reading"
    send_playback("1", "narrated words")
    assert_selector "[data-reader-target=chapterName]", text: "Second chapter"
    assert_nil shadow_value("querySelector('[data-reader-audio]')")
    # The narration reaching the chosen chapter highlights it but does not resume following.
    send_playback("2", "narrated words")
    assert_selector "[data-reader-target=follow]", text: "Manual reading"
    assert_equal "narrated words", shadow_value("querySelector('[data-reader-audio]').textContent")
    uncheck "Follow audio"
    send_playback("1", "narrated words")
    assert_selector "[data-reader-target=chapterName]", text: "Second chapter"
    assert_selector "[data-reader-target=follow]", text: "Manual reading"
  end

  test "the narration setting controls automatic reader movement and persists" do
    open_contract_book
    within("#narration-policy") do
      assert_field "Auto-scroll", checked: true
      uncheck "Auto-scroll"
    end
    within(".reader") { assert_field "Follow audio", checked: false }
    send_playback("1", "narrated words")
    assert_includes reader_text, "Olá"

    within("#narration-policy") { check "Auto-scroll" }
    within(".reader") { assert_field "Follow audio", checked: true }
    assert_reader_ready
    assert_includes reader_text, "Final narrated words"

    within(".reader") { uncheck "Follow audio" }
    within("#narration-policy") { assert_field "Auto-scroll", checked: false }
    page.execute_script("document.getElementById('narration-policy').form.reset()")
    within("#narration-policy") { assert_field "Auto-scroll", checked: false }
    visit root_path
    within("#narration-policy") { assert_field "Auto-scroll", checked: false }
  end

  test "listening from a page asks only when the highlighted audio is on another page" do
    open_contract_book
    uncheck "Follow audio"
    page.execute_script("window.listenEvents = []; document.addEventListener('reader:listen', (event) => window.listenEvents.push(event.detail))")
    send_playback("1", "narrated words")
    assert_includes reader_text, "needle"

    click_button "Listen from this page"
    assert_button "Play from this page"
    assert_equal 0, page.evaluate_script("window.listenEvents.length")
    click_button "Continue audio"
    assert_includes reader_text, "narrated words"
    assert_no_button "Continue audio"
    assert_equal 0, page.evaluate_script("window.listenEvents.length")

    click_button "Listen from this page"
    assert_no_button "Continue audio"
    assert_equal 1, page.evaluate_script("window.listenEvents.length")
  end

  test "the play choice offers playing from the page being read" do
    open_contract_book
    uncheck "Follow audio"
    page.execute_script("window.listenEvents = []; document.addEventListener('reader:listen', (event) => window.listenEvents.push(event.detail))")
    send_playback("1", "narrated words")
    click_button "Listen from this page"
    click_button "Play from this page"
    assert_no_button "Continue audio"
    assert_equal 1, page.evaluate_script("window.listenEvents.length")
    assert_includes page.evaluate_script("window.listenEvents[0].pageText"), "needle"
  end

  test "a link with no destination shows a notice and keeps the reading position" do
    open_contract_book
    click_button "Next page"
    label = find("[data-reader-target=pageLabel]").text
    [ { "data-reader-missing" => "" },
      { "data-reader-chapter" => "2", "data-reader-fragment" => "nowhere" } ].each do |attributes|
      follow_injected_link(attributes)
      assert_selector "[data-reader-target=linkNotice]", text: "This destination is unavailable in the book."
      assert_selector "[data-reader-target=chapterName]", text: "First chapter"
      assert_selector "[data-reader-target=pageLabel]", text: label
      within("[data-reader-target=linkNotice]") { click_button "OK" }
      assert_no_selector "[data-reader-target=linkNotice]"
    end
  end

  test "an inspected document with no chapters presents the empty state" do
    visit root_path
    click_button "Use sample book"
    assert_selector ".book-queue__item[data-status=ready]"
    page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      import("runtime/workspace_store").then(({readerSession}) => {
        readerSession.inspect = async () => ({chapters: []})
        done(true)
      })
    JS
    click_button "Open reader"
    assert_selector "[data-reader-target=empty]", text: "Select a chapter to start reading."
    assert_no_selector "[data-reader-target=loading]:not([hidden])"
    assert_no_selector "[data-reader-target=article]:not([hidden])"
  end

  private

  test "a PDF opens in the reader as pages with a selectable text layer" do
    visit root_path
    assert_runtime_ready
    attach_file "Book file (EPUB)", two_page_pdf
    assert_selector ".book-queue__item[data-status=ready]"
    click_button "Open reader"
    assert_pdf_ready
    assert_selector ".reader [data-reader-target=pdf] .reader__pdf-page", count: 2
    assert_selector ".reader__pdf-page canvas", count: 2
    assert_selector ".reader__pdf-text", text: "Segunda pagina do livro."
  end

  # Runs on both runtimes, so the fixture's answer stays what the Rust one returns.
  test "a PDF is listed with one chapter per page" do
    visit root_path
    attach_file "Book file (EPUB)", two_page_pdf
    assert_selector ".book-queue__item[data-status=ready]"
    click_button "Open reader"
    assert_pdf_ready
    assert_selector ".reader__chapters button", count: 2
    chapters = page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      import("runtime/workspace_store").then(({readerSession}) =>
        done(readerSession.state.chapters.map(({ index, name, sourcePath }) => [index, name, sourcePath])))
    JS
    assert_equal [ [ "1", "Page 1", "page-1" ], [ "2", "Page 2", "page-2" ] ], chapters
  end

  test "a PDF with a textless page says how many pages the narration skips" do
    notice = "We skipped 1 PDF page without selectable text (cover, image, or blank page). We narrate the rest of the book."
    visit root_path
    assert_runtime_ready
    attach_file "Book file (EPUB)", two_page_pdf(blank_page: true)
    assert_selector ".book-queue__item[data-status=ready]", text: notice
    click_button "Open reader"
    assert_pdf_ready
    assert_selector ".reader [role=status]", text: notice
  end

  test "an attached PDF survives another test generating its own fixture" do
    visit root_path
    attach_file "Book file (EPUB)", two_page_pdf
    assert_selector ".book-queue__item[data-status=ready]"

    # A second Rails worker can generate a fixture before the browser reads the first one.
    other_pdf = two_page_pdf(box: "0 0 612 2400")
    timestamp = File.mtime(other_pdf) - 5
    File.utime(timestamp, timestamp, other_pdf)

    click_button "Open reader"
    assert_pdf_ready
    assert_selector ".reader__pdf-page", count: 2
  end

  test "a PDF is listened to from the page on screen, with highlight, follow and play choice" do
    visit root_path
    assert_runtime_ready
    # Pages taller than any test window, so only one of them can be on screen.
    attach_file "Book file (EPUB)", two_page_pdf(box: "0 0 612 2400")
    assert_selector ".book-queue__item[data-status=ready]"
    click_button "Open reader"
    assert_pdf_ready
    assert_selector ".reader__pdf-text", text: "Segunda pagina do livro."
    assert_selector ".reader__chapters button"
    # This test narrates with send_playback: keep the request from starting a real conversion.
    page.execute_script(<<~JS)
      document.addEventListener('reader:listen', (event) => {
        window.listened = event.detail
        event.stopImmediatePropagation()
      }, { capture: true })
    JS

    click_button "Listen from this page"
    assert_includes page.evaluate_script("window.listened.pageText"), "Primeira pagina do livro."

    chapter = page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      import("runtime/workspace_store").then(({readerSession}) =>
        done(readerSession.state.chapters.find((chapter) => chapter.sourcePath === "page-2").index))
    JS
    # Each page of this PDF is a chapter, and the player names the one that narrates the passage.
    send_playback(chapter, "Segunda pagina do livro.")
    assert_selector ".reader__pdf-page[data-page='2'] .reader__pdf-text [data-narrated]"
    assert_pdf_scroll(-> { pdf_follow_state }) { |top| top.positive? }
    # scrollTop changes before its scroll event. Scrolling back in the same frame merges both
    # into one event, and the reader never learns that the narrated page was on screen.
    assert_selector "[data-reader-target=pageLabel]", text: /2\D+2/

    page.execute_script("document.querySelector('[data-reader-target=pdf]').scrollTop = 0")
    assert_selector "[data-reader-target=follow]", text: "Manual reading"
    click_button "Listen from this page"
    click_button "Continue audio"
    assert_pdf_scroll(-> { pdf_follow_state }) { |top| top.positive? }
  end

  # Names why the narrated page was not scrolled to: no request, paused follow or no room to scroll.
  def pdf_follow_state
    page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      import("runtime/workspace_store").then(({readerSession}) => {
        const pdf = document.querySelector("[data-reader-target=pdf]")
        const { pdfReveal, pdfMatch, followPaused, preferences } = readerSession.snapshot()
        done(JSON.stringify({ pdfReveal, matchPages: pdfMatch?.map((part) => part.page) ?? null,
          visible: readerSession.pdf.visible, followPaused, followAudio: preferences.followAudio,
          scrollHeight: pdf.scrollHeight, clientHeight: pdf.clientHeight, state: pdf.dataset.pdfState }))
      })
    JS
  end

  def assert_pdf_scroll(message = nil)
    top = nil
    page.document.synchronize(Capybara.default_max_wait_time, errors: [ Minitest::Assertion ]) do
      top = page.evaluate_script("document.querySelector('[data-reader-target=pdf]').scrollTop")
      assert yield(top)
    end
  rescue Minitest::Assertion
    flunk "PDF scrollTop is #{top}#{"; #{message.call}" if message}"
  end

  # The search field keeps focus after typing, so the PDF takes it first, as a click or Tab would.
  def press_on_pdf(name, key)
    page.execute_script(<<~JS)
      window.pdfKeys = []
      const pdf = document.querySelector("[data-reader-target=pdf]")
      pdf.addEventListener("keydown", (event) => window.pdfKeys.push(event.key), { once: true })
      pdf.focus({ preventScroll: true })
    JS
    assert page.evaluate_script("document.activeElement.matches('[data-reader-target=pdf]')"), "the PDF takes focus"
    page.driver.browser.keyboard.type(key)
    assert_equal [ name ], page.evaluate_script("window.pdfKeys")
  end

  # Records what an arrow key does to the PDF, for the failure message of a page turn.
  def trace_pdf_turns
    page.execute_script(<<~JS)
      const pdf = document.querySelector("[data-reader-target=pdf]")
      const scrollTop = Object.getOwnPropertyDescriptor(Element.prototype, "scrollTop")
      window.pdfWrites = []
      window.pdfHandled = []
      Object.defineProperty(pdf, "scrollTop", {
        configurable: true,
        get() { return scrollTop.get.call(this) },
        set(value) { window.pdfWrites.push(Math.round(value)); scrollTop.set.call(this, value) },
      })
      window.addEventListener("keydown", (event) => window.pdfHandled.push(`${event.key}:${event.defaultPrevented}`))
    JS
  end

  def pdf_turn_state
    page.evaluate_script(<<~JS)
      (() => {
        const pdf = document.querySelector("[data-reader-target=pdf]")
        const active = document.activeElement
        return JSON.stringify({
          scrollTop: pdf.scrollTop, scrollHeight: pdf.scrollHeight, clientHeight: pdf.clientHeight,
          writes: window.pdfWrites, keysHandled: window.pdfHandled,
          active: `${active.tagName} ${active.dataset.readerTarget ?? ""}`,
          label: document.querySelector("[data-reader-target=pageLabel]").textContent,
          pages: Array.from(pdf.children, (page) => [page.dataset.page, Math.round(page.getBoundingClientRect().top - pdf.getBoundingClientRect().top)]),
        })
      })()
    JS
  end

  test "a PDF is searched with next and previous, and the arrow keys turn its pages" do
    visit root_path
    attach_file "Book file (EPUB)", two_page_pdf(box: "0 0 612 2400")
    assert_selector ".book-queue__item[data-status=ready]"
    click_button "Open reader"
    assert_pdf_ready
    assert_selector ".reader__pdf-text", text: "Segunda pagina do livro."
    trace_pdf_turns
    find("[data-reader-target=search]").set("segunda")
    assert_selector ".reader__pdf-page[data-page='2'] .reader__pdf-text [data-found]"
    assert_selector "[data-reader-target=matches]", text: /1\D+1/
    assert_pdf_scroll(-> { pdf_turn_state }) { |top| top.positive? }
    # The search left the match's page on screen, so that is the page the arrows turn from.
    assert_selector "[data-reader-target=pageLabel]", text: /2\D+2/
    press_on_pdf("ArrowLeft", :left)
    assert_pdf_scroll(-> { pdf_turn_state }) { |top| top < 100 }
    assert_selector "[data-reader-target=pageLabel]", text: /1\D+2/
    press_on_pdf("ArrowRight", :right)
    assert_pdf_scroll(-> { pdf_turn_state }) { |top| top > 100 }
    find("[data-reader-target=search]").set("")
    assert_no_selector ".reader__pdf-text [data-found]"
  end

  test "the PDF text layer covers the printed line, so the highlight does too" do
    visit root_path
    attach_file "Book file (EPUB)", two_page_pdf(box: "0 0 612 792")
    assert_selector ".book-queue__item[data-status=ready]"
    click_button "Open reader"
    assert_pdf_ready
    assert_selector ".reader__pdf-text", text: "Segunda pagina do livro."
    # What a highlight paints: a range over the text, as fractions of the page.
    left, width, height, page_width = page.evaluate_script(<<~JS)
      (() => {
        const wrapper = document.querySelector(".reader__pdf-page[data-page='2']")
        const range = document.createRange()
        range.selectNodeContents(wrapper.textDivs[0])
        const text = range.getBoundingClientRect(), box = wrapper.getBoundingClientRect()
        return [(text.left - box.left) / box.width, text.width / box.width, text.height / box.width, box.width]
      })()
    JS
    # "Segunda pagina do livro." in 18 pt Helvetica is 199.1 pt wide on a 612 pt page, at x = 20.
    assert_in_delta 20.0 / 612, left, 0.005
    assert_in_delta 199.116 / 612, width, 0.005
    # One line of 18 pt text: no taller than its font's line box.
    assert_operator height * page_width, :<=, 18.0 / 612 * page_width * 1.25
  end

  test "every PDF page gets the same width, with no sideways scrolling" do
    Capybara.using_driver(:headless_chromium_with_scrollbars) do
      prefer_language("en-US")
      visit root_path
      attach_file "Book file (EPUB)", two_page_pdf(box: "0 0 612 792")
      assert_selector ".book-queue__item[data-status=ready]"
      click_button "Open reader"
      assert_pdf_ready
      widths, client, scroll, bar = page.evaluate_script(<<~JS)
        (() => {
          const pdf = document.querySelector("[data-reader-target=pdf]")
          return [Array.from(pdf.querySelectorAll(".reader__pdf-page"), (page) => page.getBoundingClientRect().width),
            pdf.clientWidth, pdf.scrollWidth, pdf.offsetWidth - pdf.clientWidth]
        })()
      JS
      detail = "page widths #{widths}, visible #{client}, content #{scroll}, scrollbar #{bar}"
      assert_operator bar, :>, 0, detail
      assert_in_delta widths.first, widths.last, 0.5, detail
      assert_operator scroll, :<=, client, detail
    end
  end

  test "a PDF page fits the reader width" do
    visit root_path
    attach_file "Book file (EPUB)", two_page_pdf(box: "0 0 612 792")
    assert_selector ".book-queue__item[data-status=ready]"
    click_button "Open reader"
    assert_pdf_ready
    assert_selector ".reader__pdf-text", text: "Segunda pagina do livro."
    client, scroll = page.evaluate_script("(() => { const pdf = document.querySelector('[data-reader-target=pdf]'); return [pdf.clientWidth, pdf.scrollWidth] })()")
    assert_operator scroll, :<=, client, "the page is cut at the right edge"
  end

  test "a tall title page picture fits one screen and keeps its shape" do
    visit root_path
    click_button "Use sample book"
    assert_selector ".book-queue__item[data-status=ready]"
    click_button "Open reader"
    assert_reader_ready
    width, height, viewport = page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      const canvas = Object.assign(document.createElement("canvas"), { width: 400, height: 4000 })
      const image = Object.assign(new Image(), { src: canvas.toDataURL() })
      document.querySelector("[data-reader-target=host]").shadowRoot.querySelector(".reader-root").prepend(image)
      image.decode().then(() => {
        const box = image.getBoundingClientRect()
        done([box.width, box.height, window.innerHeight])
      })
    JS
    assert_operator height, :<=, viewport
    assert_in_delta 10, height / width, 0.1
  end

  # The PDF reader says how far it got, so a test never guesses from the first element drawn
  # and a failure says where the reader stopped.
  def assert_pdf_ready
    return if has_selector?("[data-reader-target=pdf][data-pdf-state=ready]", wait: FIRST_PDF_WAIT)

    stopped = page.evaluate_script(<<~JS)
      (() => {
        const pdf = document.querySelector("[data-reader-target=pdf]")
        return { state: pdf?.dataset.pdfState ?? null, hidden: pdf?.hidden, pages: pdf?.children.length,
          error: document.querySelector("[data-reader-target=errorDetail]")?.textContent ?? "",
          visibility: document.visibilityState }
      })()
    JS
    flunk "the PDF reader did not become ready: #{stopped.inspect}"
  end

  # Chromium can read an attached file later, so each fixture needs its own path.
  def two_page_pdf(box: "0 0 300 200", blank_page: false)
    objects = [
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R 5 0 R#{" 8 0 R" if blank_page}] /Count #{blank_page ? 3 : 2} >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [#{box}] /Contents 4 0 R /Resources << /Font << /F1 7 0 R >> >> >>",
      pdf_text_stream("Primeira pagina do livro."),
      "<< /Type /Page /Parent 2 0 R /MediaBox [#{box}] /Contents 6 0 R /Resources << /Font << /F1 7 0 R >> >> >>",
      pdf_text_stream("Segunda pagina do livro."),
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
    ]
    objects << "<< /Type /Page /Parent 2 0 R /MediaBox [#{box}] >>" if blank_page
    body = +"%PDF-1.4\n"
    offsets = objects.each_with_index.map do |object, index|
      body.bytesize.tap { body << "#{index + 1} 0 obj\n#{object}\nendobj\n" }
    end
    xref = body.bytesize
    body << "xref\n0 #{objects.size + 1}\n0000000000 65535 f \n"
    offsets.each { |offset| body << format("%010d 00000 n \n", offset) }
    body << "trailer\n<< /Size #{objects.size + 1} /Root 1 0 R >>\nstartxref\n#{xref}\n%%EOF\n"
    directory = Dir.mktmpdir("reader-pdf-", Rails.root.join("tmp"))
    (@pdf_fixture_directories ||= []) << directory
    File.join(directory, "two_pages.pdf").tap { |path| File.binwrite(path, body) }
  end

  def pdf_text_stream(text)
    content = "BT /F1 18 Tf 20 100 Td (#{text}) Tj ET"
    "<< /Length #{content.bytesize} >>\nstream\n#{content}\nendstream"
  end

  def open_contract_book
    visit root_path
    click_button "Use sample book"
    assert_selector ".book-queue__item[data-status=ready]"
    # Only the document source is injected. The production reader adapter still
    # calls the runtime export, including in CONVERTER_RUNTIME=built runs.
    page.evaluate_async_script(<<~JS, CONTRACT.fetch("book"))
      const document = arguments[0], done = arguments[1]
      import("runtime/workspace_store").then(({readerSession}) => {
        readerSession.inspect = async () => document
        done(true)
      })
    JS
    click_button "Open reader"
    assert_reader_ready
  end

  def follow_injected_link(attributes)
    assert_reader_ready
    page.execute_script(<<~JS, attributes)
      const root = document.querySelector('[data-reader-target=host]').shadowRoot.querySelector('.reader-root')
      const link = document.createElement('a')
      link.href = '#'
      for (const [name, value] of Object.entries(arguments[0])) link.setAttribute(name, value)
      link.textContent = 'Injected link'
      root.append(link)
      link.click()
    JS
  end

  def assert_reader_ready
    assert_selector ".reader[aria-busy=false] [data-reader-target=article]:not([hidden])"
  end

  def reader_text = shadow_value("querySelector('.reader-root').textContent")

  def send_playback(chapter, text)
    page.evaluate_async_script(<<~JS, chapter, text)
      const chapterIndex = arguments[0], segmentText = arguments[1], done = arguments[2]
      import("runtime/workspace_store").then(async ({readerSession}) => {
        await readerSession.followAudio({bookId: readerSession.state.bookId, chapterIndex, segmentText})
        done(true)
      })
    JS
  end

  def shadow_value(expression)
    page.evaluate_script("document.querySelector('[data-reader-target=host]').shadowRoot.#{expression}")
  end
end
