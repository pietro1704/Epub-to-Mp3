#!/usr/bin/env ruby
# frozen_string_literal: true

# SINGLE-APP-INSTALL (Pietro 2026-12-13): after an install there must be exactly one copy of the app
# per target (same name and icon twice confuses the owner). Exit 1 and list the extras otherwise.
#
#   ruby scripts/device_farm/single_install_guard.rb android SERIAL   # one epubtomp3 package
#   ruby scripts/device_farm/single_install_guard.rb linux            # one .desktop entry, one app dir
require 'open3'

module SingleInstallGuard
  APP_PACKAGE = 'com.pietrocode.epubtomp3.flutter_app'
  PACKAGE_PATTERN = /epubtomp3|epub2mp3|pietrocode/i

  # `pm list packages` output -> every package of this app (release, debug, profile, suffixed variants).
  def self.android_packages(listing)
    listing.lines.map { |l| l.strip.delete_prefix('package:') }.select { |p| p.match?(PACKAGE_PATTERN) }
  end

  def self.android_problems(listing)
    packages = android_packages(listing)
    return ["#{APP_PACKAGE} is not installed"] unless packages.include?(APP_PACKAGE)

    (packages - [APP_PACKAGE]).map { |p| "extra package #{p}" }
  end

  # Names of the .desktop files that launch this app, from [[path, content], ...].
  def self.linux_problems(desktops, opt_dirs)
    ours = desktops.select { |_, content| content.match?(/^Name=EpubToMp3\b|epubtomp3/i) }.map(&:first)
    problems = []
    problems << "#{ours.length} launchers: #{ours.join(', ')}" if ours.length != 1
    problems << "#{opt_dirs.length} app dirs: #{opt_dirs.join(', ')}" if opt_dirs.length != 1
    problems
  end

  def self.linux_check(home = Dir.home)
    desktops = Dir.glob([File.join(home, '.local/share/applications/*.desktop'), '/usr/share/applications/*.desktop'])
                  .map { |p| [p, File.read(p)] }
                  .select { |p, c| File.basename(p).match?(/epubtomp3/i) || c.match?(/^Exec=.*epubtomp3/i) }
    dirs = Dir.glob(File.join(home, '.local/opt/epubtomp3*')).select { |p| File.directory?(p) }
    linux_problems(desktops, dirs)
  end
end

if $PROGRAM_NAME == __FILE__
  problems =
    case ARGV[0]
    when 'android'
      out, = Open3.capture2e('adb', '-s', ARGV.fetch(1), 'shell', 'pm', 'list', 'packages')
      SingleInstallGuard.android_problems(out)
    when 'linux' then SingleInstallGuard.linux_check
    else
      warn 'usage: single_install_guard.rb android SERIAL | linux'
      exit 2
    end
  problems.each { |p| warn "SINGLE_INSTALL_FAIL #{p}" }
  puts 'SINGLE_INSTALL_OK' if problems.empty?
  exit(problems.empty? ? 0 : 1)
end
