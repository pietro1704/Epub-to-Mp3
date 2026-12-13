# frozen_string_literal: true

require 'fileutils'
require 'minitest/autorun'
require 'tmpdir'
require_relative 'xctest_class_coverage'

# #2413 merged a test class that no CI job ran: it was missing from the Simulator list and the macOS
# jobs select classes by name. Every XCTestCase class must run in a job or be excluded on purpose.
class XctestClassCoverageTest < Minitest::Test
  ROOT = File.expand_path('..', __dir__)
  TESTS = 'ios/EpubToMp3/EpubToMp3Tests'

  def fixture(classes:, simulator: [], macos: [], package: [], excluded: [])
    Dir.mktmpdir do |root|
      write(root, "#{TESTS}/Fixture.swift", classes.map { |name| "final class #{name}: XCTestCase {}\n" }.join)
      write(root, '.github/ios-simulator-test-classes.txt', "# list\n#{simulator.join("\n")}\n")
      write(root, '.github/xctest-no-job-exclusions.txt', "# why\n#{excluded.join("\n")}\n")
      write(root, '.github/macos-test-classes.txt', "# list\n#{macos.join("\n")}\n")
      write(root, '.github/workflows/faber-integration.yml', "name: x\n")
      write(root, 'ios/EpubToMp3/Package.swift', "let tests = [\n#{package.map { |file| "    \"#{file}\",\n" }.join}]\n")
      yield root
    end
  end

  def write(root, path, text)
    FileUtils.mkdir_p(File.dirname(File.join(root, path)))
    File.write(File.join(root, path), text)
  end

  def test_class_run_by_no_job_is_reported
    fixture(classes: %w[OrphanTests ListedTests], simulator: %w[ListedTests]) do |root|
      assert_equal %w[OrphanTests], XctestClassCoverage.uncovered(root)
    end
  end

  def test_each_job_kind_counts_as_coverage
    fixture(classes: %w[SimTests MacTests PkgTests SkippedTests], simulator: %w[SimTests], macos: %w[MacTests],
            package: %w[Fixture.swift], excluded: %w[SkippedTests]) do |root|
      assert_empty XctestClassCoverage.uncovered(root)
    end
  end

  def test_selection_naming_a_class_that_no_longer_exists_is_reported
    fixture(classes: %w[AliveTests], simulator: %w[AliveTests], macos: %w[GoneTests]) do |root|
      assert_equal %w[GoneTests], XctestClassCoverage.stale(root)
    end
  end

  def test_every_class_list_must_stay_sorted_so_parallel_prs_merge_without_conflicts
    fixture(classes: %w[ATests BTests], simulator: %w[BTests ATests], macos: %w[ATests BTests]) do |root|
      assert_equal %w[.github/ios-simulator-test-classes.txt], XctestClassCoverage.unsorted(root)
    end
    fixture(classes: %w[ATests BTests], simulator: %w[ATests], macos: %w[BTests ATests]) do |root|
      assert_equal %w[.github/macos-test-classes.txt], XctestClassCoverage.unsorted(root)
    end
    fixture(classes: %w[ATests BTests], simulator: %w[ATests], macos: %w[BTests]) do |root|
      assert_empty XctestClassCoverage.unsorted(root)
    end
  end

  def test_repository_lists_are_sorted_and_the_macos_list_is_checked_in
    assert File.exist?(File.join(ROOT, '.github/macos-test-classes.txt'))
    assert_empty XctestClassCoverage.unsorted(ROOT), 'sort the list (LC_ALL=C sort) or run scripts/auto_rebase_list_conflicts.sh'
  end

  def test_repository_has_no_test_class_without_a_job
    assert_empty XctestClassCoverage.uncovered(ROOT), 'add the class to .github/ios-simulator-test-classes.txt, a macOS -only-testing list, or .github/xctest-no-job-exclusions.txt with a reason'
    assert_empty XctestClassCoverage.stale(ROOT), 'remove selections of classes that no longer exist'
  end
end
