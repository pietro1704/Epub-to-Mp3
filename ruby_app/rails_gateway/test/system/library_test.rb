require "application_system_test_case"

class LibraryTest < ApplicationSystemTestCase
  SAMPLE = Rails.root.join("public/sample.epub").freeze
  SAMPLE_TITLE = "Test Multi Feature Book"

  test "an imported book opens directly from the library after reloading" do
    visit root_path
    attach_file "Book file (EPUB)", SAMPLE
    row = find(".library li", text: SAMPLE_TITLE)
    book_id = row["data-book-id"]
    assert book_id.present?

    visit root_path
    assert_no_selector ".book-queue__item"
    row = find(".library li", text: SAMPLE_TITLE)
    assert_equal book_id, row["data-book-id"]
    within(row) do
      find("summary", text: "Book actions").click
      click_button "Open"
    end

    assert_selector ".reader[aria-busy=false] [data-reader-target=article]:not([hidden])"
    assert_selector "[data-reader-target=title]", text: SAMPLE_TITLE
    assert_includes page.evaluate_script(<<~JS), "experimento"
      document.querySelector('[data-reader-target=host]').shadowRoot.querySelector('.reader-root').textContent
    JS
    assert_selector ".library li", count: 1
  end

  test "a filtered empty library can add a book without discarding the search" do
    visit root_path
    attach_file "Book file (EPUB)", SAMPLE
    assert_selector ".library li", text: SAMPLE_TITLE

    within(".library") do
      fill_in "Search books", with: "No matching title"
      assert_no_selector "li"
      assert_text "No matching books."
    end
    attach_file(SAMPLE) { within(".library") { click_button "Add a book" } }
    assert_selector ".book-queue__item[data-status=ready]", count: 2

    within(".library") do
      assert_field "Search books", with: "No matching title"
      assert_no_selector "li"
      fill_in "Search books", with: ""
      assert_selector "li", text: SAMPLE_TITLE
      assert_no_button "Add a book"
    end
  end

  test "the library combines its tag filter with search and can show all books again" do
    visit root_path
    page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      import("runtime/library_workspace").then(async ({ libraryWorkspace }) => {
        const { library } = await libraryWorkspace()
        library.add({ id: "river", title: "River Story" })
        library.setTags("river", ["Fiction", "Portuguese"])
        library.add({ id: "forest", title: "Forest Story" })
        library.setTags("forest", ["Fiction"])
        library.add({ id: "guide", title: "River Guide" })
        done()
      })
    JS
    visit root_path

    within(".library") do
      assert_selector "li", count: 3
      assert_select "Tags", options: [ "All books", "Fiction", "Portuguese" ]
      select "Fiction", from: "Tags"
      assert_selector "li", count: 2
      assert_no_text "River Guide"
      fill_in "Search books", with: "River"
      assert_selector "li", text: "River Story", count: 1
      assert_no_text "Forest Story"
      fill_in "Search books", with: "Guide"
      assert_text "No matching books."
      assert_button "Add a book"
      assert_select "Tags", selected: "Fiction"
      select "All books", from: "Tags"
      assert_selector "li", text: "River Guide", count: 1
      assert_field "Search books", with: "Guide"
    end
  end

  test "context menu edits tags and removes a book with title confirmation" do
    visit root_path
    attach_file "Book file (EPUB)", SAMPLE
    row = find(".library li", text: SAMPLE_TITLE)

    within(row) do
      find("summary", text: "Book actions").click
      click_button "Edit tags"
      fill_in "Edit tags", with: "Fiction, Portuguese"
      click_button "Save"
      assert_selector "[data-field=tags]", text: "Fiction, Portuguese"
    end

    within(".library") do
      assert_select "Tags", options: [ "All books", "Fiction", "Portuguese" ]
      select "Portuguese", from: "Tags"
      assert_selector "li", text: SAMPLE_TITLE, count: 1
    end

    message = accept_confirm do
      within(find(".library li", text: SAMPLE_TITLE)) do
        find("summary", text: "Book actions").click
        click_button "Remove from library"
      end
    end
    assert_includes message, SAMPLE_TITLE

    within(".library") do
      assert_no_selector "li"
      assert_text "No books yet."
      assert_button "Add a book"
    end
  end

  test "library row shows downloading state and cancel action while its book converts" do
    visit root_path
    attach_file "Book file (EPUB)", SAMPLE
    book_id = find(".library li", text: SAMPLE_TITLE)["data-book-id"]

    page.evaluate_async_script(<<~JS, book_id)
      const [bookId, done] = arguments
      import("runtime/workspace_store").then(async ({ conversionWorkspace }) => {
        const ws = await conversionWorkspace()
        ws.update({
          phase: "converting",
          activeJobId: "job-1",
          activeBookId: bookId,
          snapshot: { chaptersCompleted: 1, chaptersTotal: 3 },
        })
        done()
      })
    JS

    row = find(".library li[data-book-id='#{book_id}'][data-downloading='true']")
    within(row) do
      assert_selector "[data-field=status]", text: "Downloading… 1/3"
      find("summary", text: "Book actions").click
      assert_button "Download entire book", disabled: true
      assert_button "Cancel download"
    end

    page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      import("runtime/workspace_store").then(async ({ conversionWorkspace }) => {
        const ws = await conversionWorkspace()
        ws.update({ phase: "finished" })
        done()
      })
    JS

    assert_no_selector ".library li[data-book-id='#{book_id}'][data-downloading='true']"
    within(find(".library li[data-book-id='#{book_id}']")) do
      assert_no_selector "[data-field=status]:not([hidden])"
      assert_no_button "Cancel download"
    end
  end
end
