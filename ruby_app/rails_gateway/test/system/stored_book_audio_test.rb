require "application_system_test_case"

class StoredBookAudioTest < ApplicationSystemTestCase
  test "storage lists the retained chapters and total bytes for each library book" do
    visit root_path
    seed_stored_audio
    visit root_path

    open_downloads
    within("details[data-controller='stored-book-audio']") do
      assert_selector "li", count: 2
      assert_selector "li", text: /Shared title.*First author.*2 downloaded chapters.*6 KB/
      assert_selector "li", text: /Shared title.*Second author.*1 downloaded chapter.*4 KB/
      assert_no_text "Orphaned title"
      assert_no_text "Legacy title"
    end
  end

  test "storage distinguishes an empty catalog from an unavailable catalog" do
    visit root_path
    open_downloads
    assert_text "No downloaded books"

    chromium.evaluate_on_new_document(<<~JS)
      const openDatabase = IDBFactory.prototype.open
      IDBFactory.prototype.open = function(name, version) {
        if (name === "ebook-tts.jobs.v1") throw new Error("Job database unavailable")
        return openDatabase.call(this, name, version)
      }
    JS
    visit root_path
    open_downloads
    within("details[data-controller='stored-book-audio']") do
      assert_selector "[role=alert]", text: "Could not load downloaded books"
      assert_no_text "No downloaded books"
    end
  end

  test "removal requires confirmation and keeps the exact source and the homonymous book" do
    visit root_path
    seed_stored_audio
    visit root_path
    open_downloads

    within(first_book_row) do
      dismiss_confirm("Downloaded audio for Shared title will be removed from this browser.") { click_button "Remove download" }
    end
    assert_selector "li", text: /First author.*2 downloaded chapters.*6 KB/
    within(first_book_row) do
      accept_confirm("Downloaded audio for Shared title will be removed from this browser.") { click_button "Remove download" }
    end
    within("details[data-controller='stored-book-audio']") do
      assert_no_selector "li", text: /First author/
      assert_selector "li", text: /Second author.*1 downloaded chapter.*4 KB/
    end

    visit root_path
    open_downloads
    within("details[data-controller='stored-book-audio']") do
      assert_selector "li", count: 1
      assert_selector "li", text: /Second author.*1 downloaded chapter.*4 KB/
    end
    assert_equal [ "first.epub", "Original file bytes" ], page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      import("runtime/library_workspace").then(async ({ libraryWorkspace }) => {
        const { books } = await libraryWorkspace()
        const file = await books.open("first")
        done(file ? [file.name, await file.text()] : null)
      })
    JS
    assert_equal %w[legacy orphan second], stored_job_ids
  end

  test "removal rechecks the tracked job after confirmation and leaves both conversions alone" do
    visit root_path
    seed_stored_audio
    visit root_path
    open_downloads
    row = first_book_row
    with_workspace(<<~JS)
      const queries = workspace.client.getRecentJobs.bind(workspace.client)
      workspace.client.getRecentJobs = async () => {
        const jobs = await queries()
        workspace.update({ activeJobId: "first-b" })
        return jobs
      }
      const cancel = workspace.client.cancel.bind(workspace.client)
      window.cancelledJobs = []
      workspace.client.cancel = async job => {
        window.cancelledJobs.push(job)
        return cancel(job)
      }
      done(true)
    JS
    within(row) { accept_confirm { click_button "Remove download" } }
    assert_selector "[role=alert]", text: "Start another conversion or reload the page"
    assert_selector "li", text: /First author.*2 downloaded chapters.*6 KB/
    assert_equal %w[first-a first-b legacy orphan second], stored_job_ids
    assert_empty page.evaluate_script("window.cancelledJobs")
  end

  test "partial removal refreshes the visible result and retries only the job left on disk" do
    visit root_path
    seed_stored_audio
    visit root_path
    open_downloads
    row = first_book_row
    with_workspace(<<~JS)
      workspace.update({ viewedDownloadId: "first-a", canViewDownloads: true })
      const store = workspace.client.repository.store
      const remove = store.remove.bind(store)
      window.failedOnce = false
      window.removalAttempts = []
      store.remove = async job => {
        window.removalAttempts.push(job)
        if (job === "first-b" && !window.failedOnce) {
          window.failedOnce = true
          throw new Error("Unable to delete the stored job")
        }
        return remove(job)
      }
      done(true)
    JS
    within(row) { accept_confirm { click_button "Remove download" } }
    assert_selector "[role=alert]", text: "Could not finish removing audio"
    assert_selector "li", text: /First author.*1 downloaded chapter.*3 KB/
    assert_equal %w[first-b legacy orphan second], stored_job_ids
    assert_equal true, with_workspace("done(workspace.state.viewedDownloadId == null)")

    within(first_book_row) { accept_confirm { click_button "Remove download" } }
    within("details[data-controller='stored-book-audio']") do
      assert_no_selector "li", text: /First author/
      assert_selector "li", text: /Second author/
    end
    assert_equal %w[first-a first-b first-b], page.evaluate_script("window.removalAttempts")
    assert_equal %w[legacy orphan second], stored_job_ids
  end

  private

  def open_downloads
    find("summary", text: "Manage book downloads").click
  end

  def first_book_row
    find("details[data-controller='stored-book-audio'] li", text: /First author/)
  end

  def stored_job_ids
    with_workspace("done((await workspace.client.getRecentJobs()).map(job => job.jobId).sort())")
  end

  def with_workspace(script)
    page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      import("runtime/workspace_store").then(async ({ conversionWorkspace }) => {
        const workspace = await conversionWorkspace()
        #{script}
      })
    JS
  end

  def seed_stored_audio
    assert_equal true, page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      Promise.all([import("runtime/job_store"), import("runtime/library_workspace")]).then(async ([jobs, libraryModule]) => {
        const { books, library } = await libraryModule.libraryWorkspace()
        const source = new File(["Original file bytes"], "first.epub", { type: "application/epub+zip" })
        await books.importBook(source, { id: "first", title: "Shared title", author: "First author" })
        library.add({ id: "second", title: "Shared title", author: "Second author" })
        const store = new jobs.IndexedDBJobStore()
        const save = (jobId, bookId, bookTitle, entries) => store.save({
          jobId, bookId,
          snapshot: { jobId, state: "finished", bookTitle },
          document: {
            jobId, bookTitle,
            chapters: [0, 1, 2].map(index => ({ index, name: `Chapter ${index + 1}`, text: "Passage" })),
          },
          preferences: { primary: { engine: "piper", model_id: "pt_BR-faber-medium" } },
          language: "en",
          audio: entries.map(([chapterIndex, kibibytes, cacheIdentity]) => ({
            chapterIndex, name: `chapter-${chapterIndex + 1}.mp3`, cacheIdentity,
            blob: new Blob([new Uint8Array(kibibytes * 1024)], { type: "audio/mpeg" }),
          })),
        })
        await save("first-a", "first", "Shared title", [[0, 1], [1, 2], [2, 50, "invalid-seal"]])
        await save("first-b", "first", "Shared title", [[0, 3]])
        await save("second", "second", "Shared title", [[0, 4]])
        await save("orphan", "removed-book", "Orphaned title", [[0, 5]])
        await save("legacy", undefined, "Legacy title", [[0, 6]])
      }).then(() => done(true), error => done(error.message))
    JS
  end
end
