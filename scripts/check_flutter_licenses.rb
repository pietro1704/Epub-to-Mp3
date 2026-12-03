# frozen_string_literal: true

# License gate for the Flutter app's resolved dependencies (licensing plan L9/L11).
# Reads .dart_tool/package_config.json (so `flutter pub get` must have run), finds
# each hosted package's license file and fails on GPL, AGPL, LGPL or an unrecognised
# or missing license. Flutter SDK packages (BSD-3-Clause, covered by the SDK's own
# LICENSE) are skipped.
#
#   ruby scripts/check_flutter_licenses.rb flutter_app

require "json"

module FlutterLicenses
  # Order matters: MPL texts mention the GPL family, so check MPL first.
  PATTERNS = [
    ["MPL-2.0", /Mozilla Public License,? (Version )?2\.0/i],
    ["AGPL", /GNU AFFERO GENERAL PUBLIC/i],
    ["LGPL", /GNU LESSER GENERAL PUBLIC/i],
    ["GPL", /GNU GENERAL PUBLIC/i],
    ["Apache-2.0", /Apache License/i],
    ["BSD", /Redistribution and use in source and binary forms/i],
    ["MIT", /Permission is hereby granted, free of charge/i],
    ["ISC", %r{Permission to use, copy, modify, and/or distribute}i],
    ["Zlib", /This software is provided 'as-is'/i]
  ].freeze
  ALLOWED = %w[MPL-2.0 Apache-2.0 BSD MIT ISC Zlib].freeze

  module_function

  def classify(text)
    PATTERNS.find { |_, pattern| text.match?(pattern) }&.first || "UNKNOWN"
  end

  def license_file(directory)
    Dir.glob(File.join(directory, "*")).find { |path| File.file?(path) && File.basename(path).match?(/\A(LICEN[CS]E|COPYING)/i) }
  end

  # Returns { package_name => license_class } for every package outside the SDK and the app.
  def scan(flutter_app)
    config_path = File.join(flutter_app, ".dart_tool/package_config.json")
    config = JSON.parse(File.read(config_path))
    config.fetch("packages").each_with_object({}) do |package, found|
      uri = package.fetch("rootUri")
      next unless uri.start_with?("file://")
      directory = uri.delete_prefix("file://")
      directory = File.expand_path(directory, File.dirname(config_path)) unless directory.start_with?("/")
      next if directory == File.expand_path(flutter_app) || sdk_package?(directory)

      file = license_file(directory)
      found[package.fetch("name")] = file ? classify(File.read(file)) : "NONE"
    end
  end

  # Flutter SDK packages live in <sdk>/packages/<name> or <sdk>/bin/cache/pkg/<name>.
  def sdk_package?(directory)
    [File.join(directory, "../.."), File.join(directory, "../../..")].any? do |sdk|
      File.exist?(File.join(sdk, "bin/flutter")) && File.exist?(File.join(sdk, "packages/flutter/pubspec.yaml"))
    end
  end

  def violations(scanned)
    scanned.reject { |_, license| ALLOWED.include?(license) }
  end
end

if $PROGRAM_NAME == __FILE__
  scanned = FlutterLicenses.scan(ARGV.fetch(0) { abort "usage: check_flutter_licenses.rb FLUTTER_APP_DIR" })
  bad = FlutterLicenses.violations(scanned)
  counts = scanned.values.tally.sort.map { |license, count| "#{license}=#{count}" }.join(" ")
  puts "scanned #{scanned.size} packages: #{counts}"
  bad.each { |name, license| warn "#{name}: #{license}" }
  exit(bad.empty? ? 0 : 1)
end
