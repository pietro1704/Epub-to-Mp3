#!/usr/bin/env ruby
# frozen_string_literal: true

# Pulls the bounded on-device log (DEVICE-LOGS-BOUNDED-20261214) into a local directory.
#   pull_device_logs.rb android SERIAL [OUT_DIR]      # run-as the debuggable-free release package via exec-out
#   pull_device_logs.rb ios DEVICE_ID [OUT_DIR]       # xcrun devicectl appDataContainer
#   pull_device_logs.rb local [OUT_DIR]               # Linux/macOS/Windows host copy
require 'fileutils'
require 'open3'

PACKAGE = 'com.pietrocode.epubtomp3.flutter_app'
IOS_BUNDLE = 'com.pietrocode.epubtomp3'
LOG_DIR = 'device-logs'
NAMES = ['device.log'] + (1..4).map { |n| "device.log.#{n}" }

def run(*command)
  out, err, status = Open3.capture3(*command)
  [status.success?, out, err]
end

def pull_android(serial, out_dir)
  NAMES.each do |name|
    ok, data, = run('adb', '-s', serial, 'exec-out', 'run-as', PACKAGE, 'cat', "files/#{LOG_DIR}/#{name}")
    File.binwrite(File.join(out_dir, name), data) if ok && !data.empty?
  end
end

def pull_ios(device, out_dir)
  ok, _out, err = run('xcrun', 'devicectl', 'device', 'copy', 'from', '--device', device,
                      '--domain-type', 'appDataContainer', '--domain-identifier', IOS_BUNDLE,
                      '--source', "Library/Application Support/#{LOG_DIR}", '--destination', out_dir)
  abort(err) unless ok
end

def pull_local(out_dir)
  base = ENV['XDG_DATA_HOME'] || File.join(Dir.home, '.local/share')
  candidates = [File.join(base, 'com.epubtomp3.flutter_app', LOG_DIR),
                # The sandboxed macOS app writes inside its container.
                File.join(Dir.home, 'Library/Containers/com.pietrocode.epubtomp3/Data/Library/Application Support', LOG_DIR)]
  source = candidates.find { |path| File.directory?(path) } or abort("no #{LOG_DIR} in #{candidates.join(', ')}")
  FileUtils.cp(Dir.glob(File.join(source, 'device.log*')), out_dir)
end

kind = ARGV.shift or abort('usage: pull_device_logs.rb android SERIAL|ios DEVICE_ID|local [OUT_DIR]')
target = kind == 'local' ? nil : ARGV.shift or abort('missing device id')
out_dir = ARGV.shift || File.join(Dir.pwd, 'device-logs-pulled')
FileUtils.mkdir_p(out_dir)
case kind
when 'android' then pull_android(target, out_dir)
when 'ios' then pull_ios(target, out_dir)
when 'local' then pull_local(out_dir)
else abort("unknown kind #{kind}")
end
puts Dir.glob(File.join(out_dir, 'device.log*')).sort
