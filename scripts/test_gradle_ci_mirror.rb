# frozen_string_literal: true

require 'minitest/autorun'
require 'yaml'

# Contract: every CI job that runs Gradle asks Google's Maven Central mirror first, through
# one CI-only init script, because repo.maven.apache.org answers 429 and Gradle does not
# fall through to the next repository after that.
class GradleCiMirrorTest < Minitest::Test
  ROOT = File.expand_path('..', __dir__)
  ACTION_DIR = File.join(ROOT, '.github/actions/gradle-maven-mirror')
  INIT = File.read(File.join(ACTION_DIR, 'maven-mirror.init.gradle.kts'))
  USES = './.github/actions/gradle-maven-mirror'
  GRADLE_JOBS = {
    'codeql.yml' => 'java-kotlin', 'ci.yml' => 'android-jvm',
    'faber-integration.yml' => 'android-package', 'release-desktop.yml' => 'android'
  }.freeze

  def test_init_script_is_https_google_mirror_only_and_first
    urls = INIT.scan(%r{https?://[^"\s]+})
    assert_equal ['https://maven-central.storage-download.googleapis.com/maven2/'], urls.uniq
    assert_includes INIT, 'addFirst(mirror)'
    refute_match(/allowInsecureProtocol|isAllowInsecureProtocol|verification|checksum/i, INIT.lines.reject { |l| l.start_with?('//') }.join)
  end

  def test_init_script_covers_the_plugin_classpath_before_the_settings_script_runs
    assert_match(/beforeSettings\s*\{[^}]*buildscript\.repositories\.mirrorFirst\(\)/m, INIT)
    assert_match(/pluginManagement\.repositories\.apply\s*\{\s*if \(isEmpty\(\)\) \{\s*google\(\)\s*gradlePluginPortal\(\)\s*\}\s*mirrorFirst\(\)/m, INIT)
  end

  def test_plugin_repository_order_is_mirror_then_google_then_plugin_portal
    block = INIT[/pluginManagement\.repositories\.apply.*?mirrorFirst\(\)/m]
    assert block.index('google()') < block.index('gradlePluginPortal()'), 'google() must precede the Plugin Portal'
    assert_operator block.index('gradlePluginPortal()'), :<, block.index('mirrorFirst()')
  end

  def test_init_script_handles_centralized_repositories_and_project_buildscripts
    assert_match(/settingsEvaluated\s*\{\s*dependencyResolutionManagement\.repositories\.mirrorFirst\(\)/m, INIT)
    assert_includes INIT, 'RepositoriesMode.PREFER_PROJECT'
    assert_match(/allprojects\s*\{\s*buildscript\.repositories\.mirrorFirst\(\)\s*if \(projectsDeclareRepositories\) repositories\.mirrorFirst\(\)/m, INIT)
  end

  # io.flutter lives only in the Flutter repository. A 404 from the mirror sends Gradle on to
  # Maven Central, and a 429 there ends the resolution before the Flutter repository is asked.
  def test_io_flutter_is_never_asked_of_the_mirror_or_maven_central
    code = INIT.lines.reject { |l| l.start_with?('//') }.join
    assert_includes code, 'excludeGroup("io.flutter")'
    helper = code[/fun RepositoryHandler\.mirrorFirst\(\) \{.*?\n\}/m]
    refute_nil helper
    # Registered where the mirror is added, so every handler the script reaches (plugins,
    # settings, buildscripts, projects) covers repositories declared later too.
    assert_includes helper, 'keepNonCentralGroupsOffMavenCentral()'
    guard = code[/fun RepositoryHandler\.keepNonCentralGroupsOffMavenCentral\(\) \{.*?\n\}/m]
    refute_nil guard
    assert_includes guard, 'configureEach'
    assert_includes guard, 'mirrorName'
    assert_includes guard, 'repo.maven.apache.org'
    assert_includes guard, 'repo1.maven.org'
    assert_operator helper.index('keepNonCentralGroupsOffMavenCentral()'), :<, helper.index('addFirst(mirror)')
  end

  # Dynamic versions (androidx.test:runner:1.2+) ask every repository for maven-metadata.xml, so
  # the repository order protects nothing: Maven Central must not be asked for androidx at all.
  def test_androidx_is_never_asked_of_the_mirror_or_maven_central
    code = INIT.lines.reject { |l| l.start_with?('//') }.join
    guard = code[/fun RepositoryHandler\.keepNonCentralGroupsOffMavenCentral\(\) \{.*?\n\}/m]
    refute_nil guard
    assert_includes guard, 'excludeGroupByRegex("androidx(\\\\..*)?")'
    assert_includes guard, 'excludeGroup("io.flutter")'
  end

  # Excluding groups one at a time left every other artifact the mirror lacks one 429 away from
  # failing the build. Every Maven Central repository must point at the mirror instead.
  def test_every_maven_central_repository_is_redirected_to_the_mirror
    code = INIT.lines.reject { |l| l.start_with?('//') }.join
    guard = code[/fun RepositoryHandler\.keepNonCentralGroupsOffMavenCentral\(\) \{.*?\n\}/m]
    refute_nil guard
    assert_includes guard, 'val central = url.host in setOf("repo.maven.apache.org", "repo1.maven.org")'
    assert_match(/configureEach \{.*if \(central\) setUrl\(mirrorUrl\)/m, guard)
  end

  # The 429s hit the app's runtime classpath, which `help` never resolves.
  def test_ci_proof_resolves_the_app_runtime_classpath
    proof = File.read(File.join(ROOT, 'scripts/ci_gradle_mirror_proof.rb'))
    assert_includes proof, "':app:dependencies', '--configuration', 'debugRuntimeClasspath'"
    assert_includes proof, 'unresolved.empty?'
    assert_includes proof, 'repo1\.maven\.org'
  end

  def test_action_installs_the_script_where_every_gradle_run_reads_it
    action = YAML.load_file(File.join(ACTION_DIR, 'action.yml'))
    assert_equal 'composite', action.dig('runs', 'using')
    script = action.dig('runs', 'steps').map { |s| s['run'] }.join
    assert_includes script, '/init.d"'
    assert_includes script, 'maven-mirror.init.gradle.kts'
    assert_includes script, 'GRADLE_USER_HOME'
  end

  def test_every_gradle_job_installs_the_mirror_before_its_first_gradle_step
    GRADLE_JOBS.each do |file, job|
      steps = YAML.load_file(File.join(ROOT, '.github/workflows', file)).dig('jobs', job, 'steps')
      mirror = steps.index { |s| s['uses'] == USES }
      refute_nil mirror, "#{file} #{job} does not install the Maven Central mirror"
      gradle = steps.index { |s| s['run'].to_s.match?(/gradlew|flutter build apk|flutter:build-apk|codeql_android_build/) }
      refute_nil gradle, "#{file} #{job} has no Gradle step"
      assert_operator mirror, :<, gradle, "#{file} #{job} installs the mirror after Gradle runs"
    end
  end

  def test_no_workflow_runs_gradle_without_the_mirror
    Dir[File.join(ROOT, '.github/workflows/*.yml')].each do |path|
      jobs = YAML.load_file(path)['jobs'] || {}
      jobs.each do |name, job|
        steps = job['steps'] || []
        next unless steps.any? { |s| s['run'].to_s.match?(/gradlew|flutter build apk|flutter:build-apk|codeql_android_build/) }

        assert steps.any? { |s| s['uses'] == USES }, "#{File.basename(path)} #{name} runs Gradle without the mirror"
      end
    end
  end

  def test_release_gets_no_cache_from_the_mirror
    release = File.read(File.join(ROOT, '.github/workflows/release-desktop.yml'))
    refute_match(%r{actions/cache}, release)
  end

  def test_ci_proves_the_bom_comes_from_the_mirror
    ci = File.read(File.join(ROOT, '.github/workflows/ci.yml'))
    assert_includes ci, 'scripts/ci_gradle_mirror_proof.rb'
    proof = File.read(File.join(ROOT, 'scripts/ci_gradle_mirror_proof.rb'))
    assert_includes proof, 'kotlin-gradle-plugins-bom/2.2.20'
    assert_includes proof, 'maven-central.storage-download.googleapis.com'
    assert_includes proof, 'GRADLE_USER_HOME'
    assert_includes proof, "'help'"
  end
end
