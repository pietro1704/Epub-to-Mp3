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
end
