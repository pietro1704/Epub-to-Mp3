# frozen_string_literal: true

# Fails when more than one copy of the app is left after an install.
#   ruby scripts/single_installed_app.rb mac-install APP   copy APP to /Applications, then check
#   ruby scripts/single_installed_app.rb mac               check this Mac
#   ruby scripts/single_installed_app.rb ios DEVICE        check a paired iPhone

require "json"
require "open3"
require "tmpdir"

module SingleInstalledApp
  BUNDLE_ID = "com.pietrocode.epubtomp3"
  NAME = "EpubToMp3"
  INSTALLED = "/Applications/EpubToMp3.app"
  LSREGISTER = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

  # Placeholders under Daemon Containers mirror the iPhone's apps; they are not installs on this Mac.
  def self.mac_copies(spotlight, launch_services)
    registered = launch_services.scan(/^path:\s+(.*\/#{NAME}\.app) \(0x\h+\)$/).flatten
    (spotlight.split("\n") + registered).uniq.reject { |path| path.include?("/Library/Daemon Containers/") }
  end

  # Same id, or same name under another id: both show as a second icon.
  def self.ios_copies(json)
    JSON.parse(json).fetch("result").fetch("apps")
        .select { |app| app["bundleIdentifier"] == BUNDLE_ID || app["name"] == NAME }
        .map { |app| "#{app["bundleIdentifier"]} #{app["version"]}" }
  end

  def self.verdict(copies, expected: nil)
    return [false, "More than one copy of #{NAME}:\n  #{copies.join("\n  ")}"] if copies.size > 1
    return [false, "The only copy is not #{expected}: #{copies.join}"] if expected && copies != [expected]

    [true, copies.empty? ? "WARNING: no copy listed; a single install could not be confirmed." : "One copy: #{copies.first}"]
  end

  def self.capture(*argv)
    output, status = Open3.capture2(*argv)
    abort "Command failed: #{argv.join(" ")}" unless status.success?

    output
  end

  def self.scan_mac
    mac_copies(capture("mdfind", "kMDItemCFBundleIdentifier == '#{BUNDLE_ID}'"), capture(LSREGISTER, "-dump"))
  end

  def self.install_mac(app)
    abort "Not an app bundle: #{app}" unless File.directory?(app)

    # Replace the bundle only; user data lives outside it.
    staged = "#{INSTALLED}.installing"
    system("ditto", app, staged, exception: true)
    system("rm", "-rf", INSTALLED, exception: true)
    File.rename(staged, INSTALLED)
    system(LSREGISTER, "-f", INSTALLED, exception: true)
    # Build products stay on disk; they only leave Launch Services.
    (scan_mac - [INSTALLED]).each { |path| system(LSREGISTER, "-u", path, out: File::NULL, err: File::NULL) }
  end

  def self.scan_ios(device)
    Dir.mktmpdir do |directory|
      report = File.join(directory, "apps.json")
      capture("xcrun", "devicectl", "device", "info", "apps", "--device", device, "--quiet", "--json-output", report)
      ios_copies(File.read(report))
    end
  end

  def self.run(arguments)
    result = case arguments
             in ["mac"] then verdict(scan_mac, expected: INSTALLED)
             in ["mac-install", app]
               install_mac(app)
               verdict(scan_mac, expected: INSTALLED)
             in ["ios", device] then verdict(scan_ios(device))
             else abort "Usage: single_installed_app.rb mac | mac-install APP | ios DEVICE"
             end
    puts result.last
    exit 1 unless result.first
  end
end

SingleInstalledApp.run(ARGV) if $PROGRAM_NAME == __FILE__
