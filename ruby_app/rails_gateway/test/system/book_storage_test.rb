require "application_system_test_case"

class BookStorageTest < ApplicationSystemTestCase
  test "an EPUB in OPFS keeps its file name when the Library reopens it" do
    visit root_path
    attach_file "Book file (EPUB)", Rails.root.join("public/sample.epub")
    book_id = find(".library li", text: "Test Multi Feature Book")["data-book-id"]
    assert_equal true, page.evaluate_async_script(<<~JS, book_id)
      const [id, done] = arguments
      import("runtime/book_files").then(({ browserBackends }) => browserBackends().opfs.read(id))
        .then(file => done(file.size > 0), () => done(false))
    JS

    visit root_path
    within(find(".library li", text: "Test Multi Feature Book")) do
      find("summary", text: "Book actions").click
      click_button "Open"
    end
    assert_selector ".reader[aria-busy=false] [data-reader-target=article]:not([hidden])"
    assert_selector "[data-reader-target=title]", text: "Test Multi Feature Book"
    assert_selector ".book-queue__item[data-book-id='#{book_id}']", text: "sample.epub"
  end

  test "real OPFS stores imports while IndexedDB books remain available" do
    visit root_path
    result = page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      Promise.all([import("runtime/book_files"), fetch("/sample.epub")]).then(async ([storage, sample]) => {
        const backends = storage.browserBackends()
        const book = await sample.blob()
        await backends.idb.write("legacy-book", book)
        const files = await storage.createBookFiles(backends)
        const root = await navigator.storage.getDirectory()
        const unrelated = await root.getFileHandle("unrelated-file", { create: true })
        await files.write("new-book", book)
        const storedInOPFS = (await backends.opfs.read("new-book"))?.size === book.size
        const legacyAvailable = (await files.read("legacy-book"))?.size === book.size
        await files.write("legacy-book", book)
        const legacyNotDuplicated = (await backends.opfs.read("legacy-book")) === null
        const bothListed = (await files.ids()).sort().join() === "legacy-book,new-book"
        await files.remove("legacy-book")
        const legacyRemoved = (await backends.idb.read("legacy-book")) === null
        await backends.idb.write("other-legacy-book", book)
        await files.clear()
        const allCleared = (await files.ids()).length === 0
        const unrelatedPreserved = (await root.getFileHandle("unrelated-file")).name === unrelated.name
        done({ backend: files.backend, storedInOPFS, legacyAvailable, legacyNotDuplicated, bothListed, legacyRemoved, allCleared, unrelatedPreserved })
      }).catch(error => done({ error: String(error) }))
    JS

    assert_equal "opfs", result.fetch("backend"), result.inspect
    assert_equal [ true ] * 7, result.values_at(
      "storedInOPFS", "legacyAvailable", "legacyNotDuplicated", "bothListed", "legacyRemoved", "allCleared", "unrelatedPreserved"
    )
  end
end
