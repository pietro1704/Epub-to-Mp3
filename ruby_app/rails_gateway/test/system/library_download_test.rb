require "application_system_test_case"

class LibraryDownloadTest < ApplicationSystemTestCase
  SAMPLE = Rails.root.join("public/sample.epub").freeze

  test "downloading a saved book converts all its chapters with the chosen voice" do
    skip "requires the built conversion runtime" unless RuntimeFixture.built_runtime?
    visit root_path
    assert_runtime_ready
    attach_file "Book file (EPUB)", SAMPLE
    id = find(".library li", text: "Test Multi Feature Book")["data-book-id"]

    visit root_path
    assert_no_selector ".book-queue__item"
    attach_file "Book file (EPUB)", SAMPLE
    other = find(".book-queue__item[data-status=ready]")["data-book-id"]
    refute_equal id, other
    fill_in "Which chapters do you want? (optional)", with: "1"
    uncheck "Use preferences"
    select "pt_BR-cadu-medium", from: "Voice for this conversion"
    page.execute_script("window.conversionFixture.delayMs = 650")

    download(id)

    assert_selector "#tab-progress[aria-selected=true]"
    assert_selector "#tab-downloads[aria-selected=true]", wait: 30
    assert_selector "[data-downloads-target=chapters] a[download='chapter-2.mp3']"
    converted = page.evaluate_async_script(<<~JS, id)
      const [id, done] = arguments
      import("runtime/workspace_store").then(async ({ bookQueue, conversionWorkspace, readerSession }) => {
        const { state, client } = await conversionWorkspace()
        const { libraryWorkspace } = await import("runtime/library_workspace")
        const { library } = await libraryWorkspace()
        const { document } = bookQueue.snapshot().find(book => book.id === id)
        done({
          bookId: state.activeBookId,
          queuedIds: bookQueue.snapshot().map(book => book.id),
          openedBook: readerSession.state.bookId ?? null,
          lastOpenedAt: library.find(id).lastOpenedAt ?? null,
          jobCount: (await client.getRecentJobs()).length,
          chapters: state.snapshot.chaptersTotal,
          expectedChapters: document.chapters.length,
          models: [...new Set(window.conversionFixture.requests.map(request => request.modelId))],
        })
      })
    JS
    assert_equal id, converted.fetch("bookId")
    assert_equal [ other, id ], converted.fetch("queuedIds")
    assert_nil converted.fetch("openedBook")
    assert_nil converted.fetch("lastOpenedAt")
    assert_equal 1, converted.fetch("jobCount")
    assert_equal converted.fetch("expectedChapters"), converted.fetch("chapters")
    assert_equal [ "pt_BR-cadu-medium" ], converted.fetch("models")
    assert_empty page.evaluate_script("performance.getEntriesByType('resource').filter(e => e.name.includes('huggingface.co'))")
  end

  test "a saved row with missing book bytes shows the library error without conversion" do
    visit root_path
    attach_file "Book file (EPUB)", SAMPLE
    id = find(".library li", text: "Test Multi Feature Book")["data-book-id"]
    page.evaluate_async_script(<<~JS, id)
      const [id, done] = arguments
      import("runtime/library_workspace")
        .then(({ libraryWorkspace }) => libraryWorkspace())
        .then(({ files }) => files.remove(id))
        .then(() => done(true))
    JS

    download(id)

    assert_selector ".library [role=alert]", text: "Could not open this book."
    assert_selector ".library li[data-book-id='#{id}']"
    assert_selector "#tab-setup[aria-selected=true]"
    assert_selector "#tab-progress[disabled]"
  end

  private

  def download(id)
    within(".library li[data-book-id='#{id}']") do
      find("summary", text: "Book actions").click
      click_button "Download entire book"
    end
  end
end
