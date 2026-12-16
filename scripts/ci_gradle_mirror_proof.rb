# frozen_string_literal: true

# CI proof that the Maven Central mirror init script covers the path that failed in
# validation 49761665705: the plugin classpath of the real flutter_app/android build
# (the Flutter plugin loader's included build needs kotlin-gradle-plugins-bom 2.2.20).
# Configure the real build with an empty GRADLE_USER_HOME holding only the init script,
# so nothing is served from a cache, and require the BOM to come from Google's mirror
# and no request to Maven Central. The app's runtime classpath is resolved too: that is
# where the 429s of validations 49837339573 and 49854670675 happened. Run from flutter_app/android after the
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
    { 'GRADLE_USER_HOME' => home }, './gradlew', 'help',
    ':app:dependencies', '--configuration', 'debugRuntimeClasspath', '--info', '--no-daemon', '--console=plain'
  )
  File.write(ENV['MIRROR_PROOF_LOG'], out) if ENV['MIRROR_PROOF_LOG']
  puts out.lines.grep(%r{kotlin-gradle-plugins-bom|repo\.maven\.apache\.org|repo1\.maven\.org|BUILD}).first(20)
  abort 'Gradle could not configure the real build' unless status.success?
  abort "BOM did not come from the mirror (expected Downloading #{EXPECTED})" unless out.include?("Downloading #{EXPECTED} ")
  # `dependencies` lists an unresolved module as FAILED without failing the build.
  unresolved = out.lines.grep(/--- .* FAILED$/)
  abort "The app classpath has unresolved modules:\n#{unresolved.first(20).join}" unless unresolved.empty?
  abort 'The app runtime classpath was not resolved' unless out.include?('androidx.test:runner:')
  # Every Maven Central repository is redirected to the mirror, so nothing may reach it.
  central = out.lines.grep(/repo\.maven\.apache\.org|repo1\.maven\.org/)
  abort "Requests reached Maven Central:\n#{central.first(20).join}" unless central.empty?
  puts "MIRROR_PROOF_OK #{EXPECTED}"
end
