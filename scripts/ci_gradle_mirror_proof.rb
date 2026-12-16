# frozen_string_literal: true

# CI proof that the Maven Central mirror init script covers the path that failed in
# validation 49761665705: the plugin classpath of the real flutter_app/android build
# (the Flutter plugin loader's included build needs kotlin-gradle-plugins-bom 2.2.20).
# Configure the real build with an empty GRADLE_USER_HOME holding only the init script,
# so nothing is served from a cache, and require the BOM to come from Google's mirror
# and no request to repo.maven.apache.org. Run from flutter_app/android after the
# wrapper bootstrap and `flutter pub get`.
require 'fileutils'
require 'open3'
require 'tmpdir'

INIT = File.expand_path('../.github/actions/gradle-maven-mirror/maven-mirror.init.gradle.kts', __dir__)
BOM = 'org/jetbrains/kotlin/kotlin-gradle-plugins-bom/2.2.20/kotlin-gradle-plugins-bom-2.2.20.pom'
EXPECTED = "https://maven-central.storage-download.googleapis.com/maven2/#{BOM}".freeze

Dir.mktmpdir('mirror-proof-home') do |home|
  FileUtils.mkdir_p(File.join(home, 'init.d'))
  FileUtils.cp(INIT, File.join(home, 'init.d', 'maven-mirror.init.gradle.kts'))
  out, status = Open3.capture2e(
    { 'GRADLE_USER_HOME' => home }, './gradlew', 'help', '--info', '--no-daemon', '--console=plain'
  )
  File.write(ENV['MIRROR_PROOF_LOG'], out) if ENV['MIRROR_PROOF_LOG']
  puts out.lines.grep(%r{kotlin-gradle-plugins-bom|repo\.maven\.apache\.org|BUILD}).first(20)
  abort 'Gradle could not configure the real build' unless status.success?
  abort "BOM did not come from the mirror (expected Downloading #{EXPECTED})" unless out.include?("Downloading #{EXPECTED} ")
  # Google-hosted artifacts (com.android.tools, androidx) 404 on Central by design; nothing
  # may be downloaded from it, and no Kotlin plugin request may reach it.
  central = out.lines.grep(/repo\.maven\.apache\.org/)
  abort "Downloaded from repo.maven.apache.org: #{central.first}" if central.any? { |l| !l.include?('Resource missing') }
  abort "Kotlin request reached repo.maven.apache.org: #{central.first}" if central.any? { |l| l.include?('org/jetbrains/kotlin') }
  puts "MIRROR_PROOF_OK #{EXPECTED}"
end
