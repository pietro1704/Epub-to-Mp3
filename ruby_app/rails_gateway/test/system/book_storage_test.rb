require "application_system_test_case"

class BookStorageTest < ApplicationSystemTestCase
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
        const bothListed = (await files.ids()).sort().join() === "legacy-book,new-book"
        await files.remove("legacy-book")
        const legacyRemoved = (await backends.idb.read("legacy-book")) === null
        await backends.idb.write("other-legacy-book", book)
        await files.clear()
        const allCleared = (await files.ids()).length === 0
        const unrelatedPreserved = (await root.getFileHandle("unrelated-file")).name === unrelated.name
        done({ backend: files.backend, storedInOPFS, legacyAvailable, bothListed, legacyRemoved, allCleared, unrelatedPreserved })
      }).catch(error => done({ error: String(error) }))
    JS

    assert_equal "opfs", result.fetch("backend"), result.inspect
    assert_equal [ true ] * 6, result.values_at(
      "storedInOPFS", "legacyAvailable", "bothListed", "legacyRemoved", "allCleared", "unrelatedPreserved"
    )
  end
end
