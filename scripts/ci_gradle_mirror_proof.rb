# frozen_string_literal: true

# CI proof that the Maven Central mirror init script is in effect: resolve the
# kotlin-gradle-plugins-bom POM (the artifact that answered 429 in validation
# 49761665705) from a throwaway project and require the Gradle log to show the
# download came from Google's mirror. Run from flutter_app/android after the wrapper bootstrap.
require 'fileutils'
require 'open3'
require 'tmpdir'

BOM = 'org/jetbrains/kotlin/kotlin-gradle-plugins-bom/2.2.20/kotlin-gradle-plugins-bom-2.2.20.pom'
EXPECTED = "https://maven-central.storage-download.googleapis.com/maven2/#{BOM}".freeze

Dir.mktmpdir('mirror-proof') do |dir|
  File.write(File.join(dir, 'settings.gradle.kts'), "rootProject.name = \"mirror-proof\"\n")
  File.write(File.join(dir, 'build.gradle.kts'), <<~KTS)
    repositories { mavenCentral() }
    val bom by configurations.creating
    dependencies { bom("org.jetbrains.kotlin:kotlin-gradle-plugins-bom:2.2.20@pom") }
    tasks.register("resolveBom") { doLast { println("resolved " + bom.resolve().single().name) } }
  KTS
  out, status = Open3.capture2e(
    './gradlew', '-p', dir, 'resolveBom', '--info', '--refresh-dependencies', '--no-daemon', '--console=plain'
  )
  puts out.lines.grep(/kotlin-gradle-plugins-bom|resolved|CiMavenCentralMirror/).first(10)
  abort 'Gradle could not resolve the BOM' unless status.success?
  abort "Download did not come from the mirror (expected #{EXPECTED})" unless out.include?("Download #{EXPECTED}")
  puts "MIRROR_PROOF_OK #{EXPECTED}"
end
