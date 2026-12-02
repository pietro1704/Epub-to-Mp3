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

  private

  def open_downloads
    find("summary", text: "Manage book downloads").click
  end

  def seed_stored_audio
    assert_equal true, page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      Promise.all([import("runtime/job_store"), import("runtime/library_workspace")]).then(async ([jobs, libraryModule]) => {
        const { library } = await libraryModule.libraryWorkspace()
        library.add({ id: "first", title: "Shared title", author: "First author" })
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
