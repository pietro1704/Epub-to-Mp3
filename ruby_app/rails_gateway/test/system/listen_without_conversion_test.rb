require "application_system_test_case"

class ListenWithoutConversionTest < ApplicationSystemTestCase
  setup do
    skip "requires the built conversion runtime" unless RuntimeFixture.built_runtime?
    visit root_path
    assert_runtime_ready
  end

  test "listening from the reader with no conversion starts one" do
    click_button "Use sample book"
    assert_text "Metadata detected. Ready.", wait: 20
    click_button "Open reader"
    assert_button "Listen from this page", wait: 20
    click_button "Listen from this page"
    page.document.synchronize(30, errors: [ Minitest::Assertion ]) do
      assert_operator page.evaluate_script("window.conversionFixture?.requests.length ?? 0"), :>, 0
    end
  end
end
