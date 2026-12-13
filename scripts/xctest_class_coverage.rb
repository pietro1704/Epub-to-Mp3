# frozen_string_literal: true

# Which CI job runs each XCTestCase class of EpubToMp3Tests. CI jobs select classes by name, so a
# class missing from every selection goes green without ever running (#2413).
#
# A class is covered by one of:
# - .github/ios-simulator-test-classes.txt (iOS Simulator job),
# - .github/macos-test-classes.txt (macOS preference and installation job),
# - a `-only-testing:EpubToMp3Tests/<Class>` line in a workflow (other macOS jobs),
# - a file listed in `let tests` of ios/EpubToMp3/Package.swift (Foundation host job),
# - .github/xctest-no-job-exclusions.txt (deliberate, with a reason in the comments).
module XctestClassCoverage
  TESTS = 'ios/EpubToMp3/EpubToMp3Tests'
  LISTS = %w[.github/ios-simulator-test-classes.txt .github/macos-test-classes.txt
             .github/xctest-no-job-exclusions.txt].freeze
  CLASS = /^\s*(?:@MainActor\s+)?(?:final\s+)?(?:public\s+|open\s+)?class\s+(\w+)\s*:\s*XCTestCase\b/

  def self.sources(root) = Dir[File.join(root, TESTS, '**/*.swift')].sort

  def self.classes(root) = sources(root).flat_map { |path| File.read(path).scan(CLASS).flatten }.uniq.sort

  def self.listed(root, relative)
    path = File.join(root, relative)
    return [] unless File.exist?(path)

    File.readlines(path, chomp: true).map(&:strip).reject { |line| line.empty? || line.start_with?('#') }
  end

  def self.selected_by_workflows(root)
    Dir[File.join(root, '.github/workflows/*.yml')].flat_map do |path|
      File.read(path).scan(%r{-only-testing:EpubToMp3Tests/(\w+)(?![\w/])}).flatten
    end.uniq
  end

  def self.in_package(root)
    package = File.join(root, 'ios/EpubToMp3/Package.swift')
    return [] unless File.exist?(package)

    files = File.read(package)[/^let tests = \[(.*?)^\]/m, 1].to_s.scan(/"([^"]+\.swift)"/).flatten
    sources(root).select { |path| files.include?(File.basename(path)) }
                 .flat_map { |path| File.read(path).scan(CLASS).flatten }
  end

  def self.covered(root)
    listed(root, '.github/ios-simulator-test-classes.txt') + listed(root, '.github/macos-test-classes.txt') +
      selected_by_workflows(root) + in_package(root) +
      listed(root, '.github/xctest-no-job-exclusions.txt')
  end

  # Classes that run in no job.
  def self.uncovered(root) = classes(root) - covered(root)

  # Selections (workflow or exclusion entries) naming a class that does not exist any more.
  def self.stale(root)
    (selected_by_workflows(root) + listed(root, '.github/macos-test-classes.txt') +
      listed(root, '.github/xctest-no-job-exclusions.txt')).uniq - classes(root)
  end

  # Lists whose entries are not in `LC_ALL=C sort` order. Sorted lists let git merge two PRs that
  # add different classes, and let scripts/auto_rebase_list_conflicts.sh resolve the rest.
  def self.unsorted(root)
    LISTS.reject do |relative|
      entries = listed(root, relative)
      entries == entries.sort_by(&:b) && entries == entries.uniq
    end
  end
end
