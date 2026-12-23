# frozen_string_literal: true

require 'minitest/autorun'
require 'yaml'
require 'json'
require 'tmpdir'
require 'open3'
require 'rbconfig'
require 'shellwords'
require_relative 'run_ci_contracts'

class CiRuntimeScopeTest < Minitest::Test
  def assert_pinned_action(action, value)
    assert_match(/\A#{Regexp.escape(action)}@[0-9a-f]{40}(?:\s+#.*)?\z/, value)
  end

  def selected_faber_matrix(faber, event_name:, workflow_inputs:)
    expression = faber.fetch('jobs').fetch('macos-preferences').fetch('strategy').fetch('matrix').fetch('include')
    intel_gate = "inputs.macos_only == true && github.event_name == 'pull_request'"
    intel_dispatch = "github.event_name == 'workflow_dispatch' && inputs.intel_only == true"
    structure = /\A\$\{\{ fromJSON\(\(#{intel_gate} \|\| #{intel_dispatch}\) && '(?<intel>\[[^']+\])' \|\| inputs.macos_only == true && '(?<arm>\[[^']+\])' \|\| '(?<full>\[[^']+\])'\) \}\}\z/
    match = structure.match(expression)
    assert match, 'Matrix must select the explicit app gate or dispatch-only Intel mode before the full matrix'
    gate = workflow_inputs.fetch('macos_only', false)
    intel = (gate && event_name == 'pull_request') || (workflow_inputs.fetch('intel_only', false) && event_name == 'workflow_dispatch')
    mode = intel ? 'intel' : (gate ? 'arm' : 'full')
    JSON.parse(match[mode])
  end

  def setup
    @workflow = YAML.load_file(File.expand_path('../.github/workflows/ci.yml', __dir__))
    @root = Dir.mktmpdir('ci-scope-contract-')
    @git = File.join(@root, 'git')
    File.write(@git, "#!/bin/sh\n[ \"$1\" = diff ] || exit 63\ncase \" $* \" in *\" --no-renames \"*) ;; *) exit 64 ;; esac\nprintf '%s' \"$FIXTURE_PATHS\" | tr '\\n' '\\000'\nexit \"${FIXTURE_GIT_EXIT:-0}\"\n")
    File.chmod(0o700, @git)
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def scope(paths, full: false, base: 'a' * 40, event: 'pull_request', git_exit: '0', evidence_scope: nil)
    script = @workflow.fetch('jobs').fetch('changes').fetch('steps').find { |step| step['id'] == 'scope' }.fetch('run')
    output = File.join(@root, 'output')
    File.write(output, '')
    _, err, status = Open3.capture3({ 'PATH' => "#{@root}:#{ENV.fetch('PATH')}", 'FULL_VALIDATION' => full.to_s,
      'EVENT_NAME' => event, 'BASE_SHA' => base, 'EVIDENCE_SCOPE' => evidence_scope.to_s, 'GITHUB_OUTPUT' => output,
      'FIXTURE_PATHS' => paths.join("\n"), 'FIXTURE_GIT_EXIT' => git_exit }, RbConfig.ruby, '-e', script)
    outputs = File.readlines(output, chomp: true).to_h { |line| line.split('=', 2) }
    contracts = outputs.delete('contracts')
    @platforms = %w[ios_simulator macos_app].to_h { |key| [key, outputs.delete(key)] }
    [outputs, status, err, contracts]
  end

  def test_manual_branch_evidence_scope_selects_exactly_the_named_runtime_without_a_diff
    result, status, err, = scope([], event: 'workflow_dispatch', base: '', git_exit: '1', evidence_scope: 'rust')
    assert status.success?, err
    assert_equal ['rust'], result.select { |_, value| value == 'true' }.keys
    result, status, err, = scope([], event: 'workflow_dispatch', base: '', git_exit: '1', evidence_scope: 'apple')
    assert status.success?, err
    assert_equal %w[apple native_host], result.select { |_, value| value == 'true' }.keys.sort
    result, status, = scope([], event: 'workflow_dispatch', base: '', git_exit: '1', evidence_scope: 'all')
    assert status.success?
    assert result.values.all?('true')
    _, status, = scope([], event: 'workflow_dispatch', base: '', evidence_scope: 'bogus')
    refute status.success?
  end

  def test_documentation_changes_skip_runtimes_and_host_contracts_but_not_packaging
    result, status, err, contracts = scope(['docs/guide.md'])
    assert status.success?, err
    assert_equal %w[rust flutter android apple rails lockfile native_host].to_h { |name| [name, 'false'] }, result
    assert_equal 'false', contracts
    guard = @workflow.fetch('jobs').fetch('production-packaging-guard')
    refute guard.key?('if')
    assert_equal 'changes', guard.fetch('needs')
    boundary = guard.fetch('steps').find { |step| step['name'] == 'Check production packaging boundary' }
    refute boundary.key?('if')
    assert_equal 'bash scripts/guard_no_python_production.sh', boundary.fetch('run')
    %w[rust flutter android apple rails lockfile native_host contracts].each do |name|
      assert_equal "${{ steps.scope.outputs.#{name} }}", @workflow.fetch('jobs').fetch('changes').fetch('outputs').fetch(name)
    end
  end

  def test_only_explicit_documentation_paths_skip_host_contracts
    [['README.md'], ['CHANGELOG.md'], ['docs/reader guide.md'], ['README.md', 'docs/agents/runtime.md']].each do |paths|
      _, status, err, contracts = scope(paths)
      assert status.success?, err
      assert_equal 'false', contracts, paths.inspect
    end
    [[], ['AGENTS.md'], ['mise.toml'], ['docs/generator.rb'], ['unknown.file'],
      ['scripts/host_tool.rb'], ['ruby_app/rails_gateway/app/models/x.rb'], ['flutter_app/lib/main.dart'],
      ['README.md', 'scripts/run_ci_contracts.rb'], ['scripts/deleted.rb', 'docs/moved.md']].each do |paths|
      _, status, err, contracts = scope(paths)
      assert status.success?, err
      assert_equal 'true', contracts, paths.inspect
    end
  end

  def test_guard_rejects_missing_or_malformed_host_contract_selection
    steps = @workflow.fetch('jobs').fetch('production-packaging-guard').fetch('steps')
    selection = steps.find { |step| step['name'] == 'Require explicit host contract selection' }
    refute_nil selection
    refute selection.key?('if')
    assert_equal '${{ needs.changes.outputs.contracts }}', selection.fetch('env').fetch('HOST_CONTRACTS')
    %w[true false].each do |value|
      assert Open3.capture3({ 'HOST_CONTRACTS' => value }, 'bash', '-c', selection.fetch('run')).last.success?
    end
    ['', 'TRUE', 'unknown'].each do |value|
      refute Open3.capture3({ 'HOST_CONTRACTS' => value }, 'bash', '-c', selection.fetch('run')).last.success?
    end
    names = ['Set up Ruby for host workflow checks', 'Install host test dependency',
      'Set up mise for task metadata checks', 'Install scoped host contract tools',
      'Verify host workflow guards and collaboration regressions']
    names.each do |name|
      step = steps.find { |entry| entry['name'] == name }
      assert_equal "needs.changes.outputs.contracts == 'true'", step.fetch('if'), name
      assert_operator steps.index(selection), :<, steps.index(step)
    end
  end

  def test_runtime_jobs_can_start_before_contracts_finish_but_gate_waits_for_both
    jobs = @workflow.fetch('jobs')
    runtimes = %w[rust flutter android-jvm apple-app ios-simulator rails-web jni-contracts rails-browser rust-audit]
    runtimes.each { |name| assert_equal ['changes'], Array(jobs.fetch(name).fetch('needs')), name }
    assert_equal (%w[changes production-packaging-guard] + runtimes).sort,
      jobs.fetch('pr-gate').fetch('needs').sort
    assert_equal 'always()', jobs.fetch('pr-gate').fetch('if')
  end

  # A macOS-only change must not queue the ~10 minute iOS Simulator suite, nor the reverse.
  def test_platform_exclusive_apple_changes_skip_the_other_platform_suite
    base = 'ios/EpubToMp3/EpubToMp3'
    { "#{base}/Features/Reader/Views/MacReaderViewController.swift" => %w[true false],
      'ios/EpubToMp3/EpubToMp3Tests/MacReaderTests.swift' => %w[true false],
      '.github/macos-test-classes.txt' => %w[true false],
      "#{base}/App/IOSRootContainer.swift" => %w[false true],
      '.github/ios-simulator-test-classes.txt' => %w[false true],
      "#{base}/Features/Reader/Views/ReaderPageView.swift" => %w[true true] }.each do |path, (macos, simulator)|
      result, status, err = scope([path])
      assert status.success?, err
      assert_equal 'true', result['apple'], path
      assert_equal macos, @platforms['macos_app'], "macos_app #{path}"
      assert_equal simulator, @platforms['ios_simulator'], "ios_simulator #{path}"
    end
    scope(['ios/EpubToMp3/EpubToMp3/Shared/MacThing.swift', "ios/EpubToMp3/EpubToMp3/App/IOSAppShell.swift"])
    assert_equal %w[true true], @platforms.values_at('macos_app', 'ios_simulator'), 'a mixed change runs both'
    scope(['docs/guide.md'])
    assert_equal %w[false false], @platforms.values_at('macos_app', 'ios_simulator')
    scope([], full: true)
    assert_equal %w[true true], @platforms.values_at('macos_app', 'ios_simulator'), 'full validation runs both'
  end

  def test_platform_and_shared_runtime_dependencies
    { 'ruby_app/rails_gateway/app/models/x.rb' => %w[rails], 'flutter_app/lib/main.dart' => %w[flutter],
      'ruby_app/rails_gateway/config/routes.rb' => %w[rails], 'scripts/host_tool.rb' => [], 'crates/converter-server/src/main.rs' => %w[rust],
      'ios/EpubToMp3/EpubToMp3/App/EpubToMp3App.swift' => %w[apple],
      'ios/EpubToMp3/Package.swift' => %w[apple],
      '.github/ios-simulator-test-classes.txt' => %w[apple],
      '.github/macos-test-classes.txt' => %w[apple],
      'native/piper-runtime/src/lib.rs' => %w[rust apple flutter android],
      'crates/converter-ffi/src/lib.rs' => %w[rust apple flutter android],
      'Cargo.lock' => %w[rust apple flutter android rails lockfile],
      'Cargo.toml' => %w[rust apple flutter android rails lockfile],
      'rust-toolchain.toml' => %w[rust apple flutter android rails],
      'mise.toml' => %w[rust apple flutter android rails native_host],
      'mise.lock' => %w[rust apple flutter android rails native_host],
      '.github/workflows/ci.yml' => %w[rust apple flutter android rails native_host],
      '.github/workflows/post-merge-validation.yml' => %w[rust apple flutter android rails native_host],
      '.github/workflows/faber-integration.yml' => %w[rust apple flutter android rails native_host],
      '.github/workflows/converter-ffi.yml' => %w[rust apple flutter android],
      '.github/actions/rust-build-cache/action.yml' => %w[rust apple flutter android rails],
      # The root Dockerfile is the Rails image, so it selects the Rails job.
      'Dockerfile' => %w[rails], '.dockerignore' => %w[rails], '.hf-runtime' => %w[rails],
      'Cargo.lock.notes.md' => [],
      'crates/converter-core/src/lib.rs' => %w[rust apple flutter rails],
      'crates/converter-wasm/src/lib.rs' => %w[rust rails] }.each do |path, expected|
      result, status, err = scope([path])
      assert status.success?, err
      assert_equal expected.sort, result.select { |_, value| value == 'true' }.keys.sort, path
    end
  end

  def test_pr_checks_that_used_to_break_master_follow_their_areas
    { 'scripts/native_job.rb' => %w[apple native_host], 'scripts/mac_build_budget.rb' => %w[apple native_host],
      'config/mac-build-budget.json' => %w[apple native_host], 'tools/DeviceWorkflow/Package.swift' => %w[apple native_host],
      'scripts/test_native_task_wiring.rb' => %w[apple native_host], '.github/workflows/native-hook-safety.yml' => %w[apple native_host],
      'scripts/fetch_onnxruntime_macos.rb' => %w[apple], 'scripts/prepare_onnxruntime_macos.rb' => %w[apple],
      'scripts/capture_native_test_metadata.rb' => %w[apple],
      'crates/converter-core/Cargo.toml' => %w[rust apple flutter rails lockfile],
      '.github/workflows/rust-dependency-audit.yml' => %w[lockfile],
      'ruby_app/rails_gateway/test/system/real_browser_model_test.rb' => %w[rails],
      'scripts/host_tool.rb' => [] }.each do |path, expected|
      result, status, err = scope([path])
      assert status.success?, err
      assert_equal expected.sort, result.select { |_, value| value == 'true' }.keys.sort, path
    end
  end

  def test_multi_file_and_deleted_paths_are_classified
    result, status, err = scope(['docs/removed.md', 'ruby_app/rails_gateway/app/deleted.rb', 'flutter_app/lib/new.dart'])
    assert status.success?, err
    assert_equal %w[flutter rails], result.select { |_, value| value == 'true' }.keys.sort
  end

  def test_deleted_or_renamed_shared_source_keeps_its_consumers
    # --no-renames makes both the removed and new names visible to classification.
    result, status, err = scope(['crates/converter-core/src/deleted.rs', 'docs/moved.md'])
    assert status.success?, err
    assert_equal %w[apple flutter rails rust], result.select { |_, value| value == 'true' }.keys.sort
  end

  def test_full_validation_uses_every_runtime_without_pr_context
    result, status, err, contracts = scope(['README.md'], full: true, base: '', event: 'push')
    assert status.success?, err
    assert result.values.all? { |value| value == 'true' }
    assert_equal 'true', contracts
  end

  def test_missing_identity_and_failed_diff_fail_closed
    [['', '0'], ['a' * 40, '1'], ['refs/heads/master', '0']].each do |base, exit_code|
      result, status, _, contracts = scope(['README.md'], base: base, git_exit: exit_code)
      refute status.success?
      assert_empty result
      assert_nil contracts
    end
  end

  def test_manual_scoped_validation_requires_explicit_base
    _, status, err = scope(['ruby_app/app.rb'], event: 'workflow_dispatch')
    assert status.success?, err
    _, status, = scope([], event: 'workflow_dispatch', base: '')
    refute status.success?
  end

  def gate(scopes, results = {}, integrated = false, ios_simulator_enabled = true)
    scopes = (@platforms || {}).compact.merge(scopes) unless scopes.key?('macos_app')
    needs = { 'changes' => { 'result' => 'success', 'outputs' => scopes },
      'production-packaging-guard' => { 'result' => 'success' } }
    { 'rust' => 'rust', 'flutter' => 'flutter', 'android-jvm' => 'android',
      'apple-app' => 'macos_app', 'ios-simulator' => 'ios_simulator', 'rails-web' => 'rails', 'jni-contracts' => 'rust', 'rails-browser' => 'rails',
      'rust-audit' => 'lockfile' }.each do |job, name|
      skip_integrated = %w[apple-app android-jvm jni-contracts rails-browser rust-audit].include?(job) ||
        (job == 'ios-simulator' && ios_simulator_enabled == false)
      selected = scopes[name] == 'true' && !(skip_integrated && integrated == true)
      needs[job] = { 'result' => selected ? 'success' : 'skipped' }
    end
    results.each { |job, result| needs.fetch(job)['result'] = result }
    script = @workflow.fetch('jobs').fetch('pr-gate').fetch('steps').first.fetch('run')
    Open3.capture3({ 'NEEDS_JSON' => JSON.generate(needs), 'INTEGRATED_VALIDATION' => integrated.to_s,
      'IOS_SIMULATOR_ENABLED' => ios_simulator_enabled.to_s }, RbConfig.ruby, '-e', script).last
  end

  def test_native_app_gate_rejects_failures_and_integrated_validation_avoids_duplicate_app_runs
    scopes = %w[rust flutter android apple ios_simulator macos_app rails lockfile native_host].to_h { |name| [name, 'false'] }.merge('apple' => 'true', 'ios_simulator' => 'true', 'macos_app' => 'true')
    assert gate(scopes).success?
    %w[failure cancelled skipped].each { |result| refute gate(scopes, 'apple-app' => result).success? }
    %w[failure cancelled skipped].each { |result| refute gate(scopes, 'ios-simulator' => result).success? }
    refute gate(scopes, { 'ios-simulator' => 'skipped' }, false, false).success?, 'PR gate never skips ios-simulator'
    refute gate(scopes, { 'ios-simulator' => 'skipped' }, true, true).success?
    assert gate(scopes, {}, true, true).success?
    assert gate(scopes, {}, true, false).success?, 'post-merge may skip ios-simulator when scope marks it validated'
    refute gate(scopes, { 'ios-simulator' => 'success' }, true, false).success?
    refute gate(scopes, { 'apple-app' => 'success' }, true).success?
    refute gate(scopes, {}, 'unknown').success?
  end

  def test_gate_accepts_only_confirmed_scopes_and_matching_results
    scopes = %w[rust flutter android apple ios_simulator macos_app rails lockfile native_host].to_h { |name| [name, 'false'] }.merge('flutter' => 'true')
    assert gate(scopes).success?
    %w[failure cancelled skipped].each { |result| refute gate(scopes, 'flutter' => result).success? }
    rails = scopes.merge('rails' => 'true')
    assert gate(rails).success?
    %w[failure cancelled skipped].each { |result| refute gate(rails, 'rails-web' => result).success? }
    refute gate(scopes, 'changes' => 'failure').success?
    %w[failure cancelled skipped].each do |result|
      refute gate(scopes, 'production-packaging-guard' => result).success?
    end
    refute gate(scopes.reject { |name, _| name == 'rust' }).success?
    refute gate(scopes.reject { |name, _| name == 'rails' }).success?
    refute gate(scopes.merge('rails' => 'unknown')).success?
    # The retired React web job and wasm scope must not be accepted any more.
    refute_includes @workflow.fetch('jobs').fetch('pr-gate').fetch('needs'), 'web'
    refute @workflow.fetch('jobs').fetch('changes').fetch('outputs').key?('wasm')
    refute @workflow.fetch('jobs').key?('web')
    refute gate(scopes, 'rust' => 'success').success?
  end
  def test_redundant_workflows_have_concrete_replacements
    workflows = File.expand_path('../.github/workflows', __dir__)
    refute File.exist?(File.join(workflows, 'rust-format-preview.yml'))
    refute File.exist?(File.join(workflows, 'dependabot-flush.yml'))
    rust_commands = @workflow.fetch('jobs').fetch('rust').fetch('steps').filter_map { |step| step['run'] }
    assert_includes rust_commands, 'mise exec -- cargo fmt --all -- --check'
    assert File.file?(File.join(workflows, 'auto-merge-dependabot.yml'))
    events = @workflow.fetch('on', @workflow[true])
    refute events.key?('push')
    assert_equal false, events.fetch('workflow_call').fetch('inputs').fetch('full_validation').fetch('default')
    assert_equal false, events.fetch('workflow_dispatch').fetch('inputs').fetch('full_validation').fetch('default')
  end

  def test_pr_jobs_have_no_python_or_react_web_and_keep_flutter_cargo_free
    refute @workflow.fetch('jobs').key?('python-tests')
    refute_match(/\bpython3?\b|pytest|ruff/i, File.read(File.expand_path('../.github/workflows/ci.yml', __dir__)))
    refute @workflow.fetch('jobs').key?('web')
    refute_match(/web\/package|npm ci|working-directory: web/, File.read(File.expand_path('../.github/workflows/ci.yml', __dir__)))
    assert_equal '0', @workflow.fetch('jobs').fetch('flutter').fetch('env').fetch('EPUB_DART_FABER_INTEGRATION')
    refute_includes @workflow.fetch('jobs').fetch('flutter').fetch('steps').filter_map { |step| step['run'] }.join("\n"), 'cargo build'
  end

def test_reusable_jobs_cannot_share_the_callers_concurrency_group
  groups = %w[converter-ffi flutter-rust-faber].map do |name|
    workflow = YAML.load_file(File.expand_path("../.github/workflows/#{name}.yml", __dir__))
    group = workflow.fetch('concurrency').fetch('group')
    assert group.start_with?("#{name}-"), 'Reusable workflows inherit github.workflow from the caller'
    group
  end
  assert_equal groups.size, groups.uniq.size
  faber = YAML.load_file(File.expand_path('../.github/workflows/faber-integration.yml', __dir__))
  jobs = faber.fetch('jobs')
  %w[ffi-jni android-package].each do |job|
    assert_equal "${{ inputs.macos_only != true && !(github.event_name == 'workflow_dispatch' && inputs.intel_only == true) }}", jobs.fetch(job).fetch('if')
  end
  # Post-merge runs the browser conversion as its own job and passes browser_runtime: false.
  assert_equal "${{ inputs.macos_only != true && format('{0}', inputs.browser_runtime) != 'false' && !(github.event_name == 'workflow_dispatch' && inputs.intel_only == true) }}", jobs.fetch('rails-browser-runtime').fetch('if')
  assert_equal "format('{0}', inputs.macos_preferences) != 'false'", jobs.fetch('macos-preferences').fetch('if')
  group = faber.fetch('concurrency').fetch('group')
  assert_includes group, "github.event_name == 'workflow_dispatch'"
  assert_includes group, 'inputs.intel_only == true'
  assert_includes group, 'intel-only'
  assert_includes group, 'full'
  assert_includes group, 'app-gate'
end

def test_faber_intel_only_is_dispatch_only_and_leaves_reusable_calls_full
  faber = YAML.load_file(File.expand_path('../.github/workflows/faber-integration.yml', __dir__))
  events = faber.fetch('on', faber[true])
  dispatch_inputs = events.fetch('workflow_dispatch').fetch('inputs')
  assert_equal({ 'type' => 'boolean', 'default' => false }, dispatch_inputs.fetch('intel_only').slice('type', 'default'))
  refute events.fetch('workflow_call').fetch('inputs').key?('intel_only')

  expected_full = [
    { 'os' => 'macos-15', 'arch' => 'arm64' },
    { 'os' => 'macos-15-intel', 'arch' => 'x86_64' }
  ]
  expected_intel = [{ 'os' => 'macos-15-intel', 'arch' => 'x86_64' }]
  defaults = dispatch_inputs.to_h { |name, config| [name, config.fetch('default', false)] }
  assert_equal expected_full, selected_faber_matrix(faber, event_name: 'workflow_dispatch', workflow_inputs: defaults)
  assert_equal expected_intel, selected_faber_matrix(faber, event_name: 'workflow_dispatch', workflow_inputs: defaults.merge('intel_only' => true))

  call_inputs = events.fetch('workflow_call').fetch('inputs').to_h { |name, config| [name, config.fetch('default', false)] }
  assert_equal false, call_inputs.fetch('macos_only')
  refute dispatch_inputs.key?('macos_only')
  assert_equal expected_intel, selected_faber_matrix(faber, event_name: 'pull_request', workflow_inputs: call_inputs.merge('macos_only' => true))
  assert_equal [expected_full.first], selected_faber_matrix(faber, event_name: 'workflow_dispatch', workflow_inputs: call_inputs.merge('macos_only' => true))
  assert_equal expected_full, selected_faber_matrix(faber, event_name: 'workflow_dispatch', workflow_inputs: call_inputs),
    'A reusable caller event may be workflow_dispatch, but undeclared workflow_call inputs keep the full matrix'
  assert_equal expected_full, selected_faber_matrix(faber, event_name: 'pull_request', workflow_inputs: defaults.merge('intel_only' => true))

  post_merge = YAML.load_file(File.expand_path('../.github/workflows/post-merge-validation.yml', __dir__))
  assert_equal true, post_merge.fetch('jobs').fetch('ci').fetch('with').fetch('full_validation')
  refute post_merge.fetch('jobs').fetch('faber').fetch('with', {}).key?('intel_only')
end

def test_full_client_suites_replace_duplicate_subset_runs
  rails_steps = @workflow.fetch('jobs').fetch('rails-web').fetch('steps')
  flutter_steps = @workflow.fetch('jobs').fetch('flutter').fetch('steps')
  assert_includes rails_steps.filter_map { |step| step['run'] }, 'mise run rails:web:test'
  assert flutter_steps.any? { |step| step['run'].to_s.include?('mise run flutter:test') }
  [rails_steps, flutter_steps].each do |steps|
    refute steps.any? { |step| step['run'].to_s.include?('bash scripts/check_direct_runtime_boundary.sh') }
  end
end

  def test_foundation_run_shares_the_apple_app_gate_runner
    app = @workflow.fetch('jobs').fetch('apple-app')
    integrated = "inputs.full_validation == true && github.ref == 'refs/heads/master' && contains(github.workflow_ref, '/.github/workflows/post-merge-validation.yml@')"
    assert_equal "needs.changes.outputs.macos_app == 'true' && !(#{integrated})", app.fetch('if')
    assert_equal "${{ #{integrated} }}", @workflow.fetch('jobs').fetch('pr-gate').fetch('steps').first.fetch('env').fetch('INTEGRATED_VALIDATION')
    assert_equal './.github/workflows/faber-integration.yml', app.fetch('uses')
    assert_equal({ 'macos_only' => true, 'native_host_tests' => "${{ needs.changes.outputs.native_host == 'true' }}" }, app.fetch('with'))
    refute File.exist?(File.expand_path('../.github/workflows/app-foundation-history.yml', __dir__))
    refute @workflow.fetch('jobs').key?('apple-foundation'), 'Foundation tests share the Apple app gate runner'
    refute_includes @workflow.fetch('jobs').fetch('pr-gate').fetch('needs'), 'apple-foundation'
    faber = YAML.load_file(File.expand_path('../.github/workflows/faber-integration.yml', __dir__))
    mac = faber.fetch('jobs').fetch('macos-preferences')
    assert_equal '/Applications/Xcode_16.4.app/Contents/Developer', mac.fetch('env').fetch('DEVELOPER_DIR')
    assert_includes mac.fetch('env').fetch('MISE_ENABLE_TOOLS'), "'rust,ruby'"
    foundation = mac.fetch('steps').find { |step| step['name'] == 'Test the Foundation-only Apple production seam' }
    refute_nil foundation
    assert_equal "env.PRIMARY_MAC_TESTS == 'true'", foundation.fetch('if')
    assert_includes foundation.fetch('run'), 'mise run apple:foundation:test'
    assert_includes foundation.fetch('run'), 'set -o pipefail'
    history = mac.fetch('steps').find { |step| step['name'] == 'Require the conversion history regression suite' }
    refute_nil history
    assert_equal foundation.fetch('if'), history.fetch('if')
    assert_operator mac.fetch('steps').index(foundation), :<, mac.fetch('steps').index(history)
    assert_equal "Faber macOS preferences and installation (${{ inputs.macos_only == true && 'arm64' || matrix.arch }})", mac.fetch('name')
    assert_equal "${{ matrix.arch == 'arm64' || inputs.macos_only == true || inputs.fallback_sha != '' }}", mac.fetch('env').fetch('PRIMARY_MAC_TESTS')
    evidence = File.join(@root, '.reports/tts-preferences')
    FileUtils.mkdir_p(evidence)
    execute = lambda do |log|
      File.write(File.join(evidence, 'apple-foundation-test.log'), log)
      Open3.capture3(RbConfig.ruby, '-e', history.fetch('run'), chdir: @root).last
    end
    suite = "Test Suite 'ConversionHistoryReaderTests' passed at 2026-10-20.\n  Executed 4 tests, with 0 failures (0 unexpected) in 0.003 seconds\n"
    assert execute.call(suite).success?
    refute execute.call(suite.sub('4 tests', '0 tests')).success?
    refute execute.call(suite.sub('with 0 failures', 'with 1 test skipped and 0 failures')).success?
    refute execute.call(suite + "Test Case '-[AppFoundationTests.ConversionHistoryReaderTests testHistory]' skipped (0.001 seconds).\n").success?

    faber_commands = mac.fetch('steps').filter_map { |step| step['run'] }.join("\n")
    artifact = faber.fetch('jobs').fetch('macos-preferences').fetch('steps').find { |step| step['name'] == 'Retain macOS XCTest evidence' }
    assert_equal "${{ inputs.macos_only == true && 'apple-app-gate' || 'faber-macos-prefs' }}-${{ matrix.arch }}", artifact.fetch('with').fetch('name')
    %w[build-for-testing test-without-building].each do |action|
      assert_includes faber_commands, "ruby ../../scripts/native_job.rb build -- xcodebuild #{action}"
    end

    package = File.read(File.expand_path('../ios/EpubToMp3/Package.swift', __dir__))
    assert_includes package, '"Features/Conversion/Services/SpeechModelLibraryClient.swift"'
    assert_includes package, '"Shared/Configuration/LocalSpeechModelReadiness.swift"'
  end

  def test_android_jvm_retries_only_remote_dependency_failures
    step = @workflow.fetch('jobs').fetch('android-jvm').fetch('steps').find do |entry|
      entry['name'] == 'Run Android JVM tests without packaging Flutter assets'
    end
    log = File.join(@root, 'gradle-invocations')
    File.write(File.join(@root, 'mise'), <<~SH, perm: 0o700)
      #!/bin/bash
      echo run >> "$INVOCATIONS"
      if [[ $(wc -l < "$INVOCATIONS") == 2 && "$RECOVER" == true ]]; then exit 0; fi
      echo "$GRADLE_ERROR" >&2
      exit 42
    SH
    File.write(File.join(@root, 'sleep'), "#!/bin/bash\n[[ $1 == 30 ]]\n", perm: 0o700)
    execute = lambda do |error, recover|
      File.write(log, '')
      output, stderr, status = Open3.capture3({ 'PATH' => "#{@root}:#{ENV.fetch('PATH')}", 'RUNNER_TEMP' => @root,
        'INVOCATIONS' => log, 'GRADLE_ERROR' => error, 'RECOVER' => recover.to_s }, 'bash', '-e', '-c', step.fetch('run'))
      [status.exitstatus, File.readlines(log).size, output + stderr]
    end
    rate_limit = "Could not GET 'https://repo.maven.apache.org/maven2/example'. Received status code 429 from server: Too Many Requests"
    assert_equal [0, 2], execute.call(rate_limit, true).first(2)
    assert_equal [42, 2], execute.call(rate_limit, false).first(2)
    remote = "Could not resolve group:artifact:version.\n> Could not HEAD 'https://plugins.gradle.org/m2/example'. Read timed out"
    assert_equal [0, 2], execute.call(remote, true).first(2)
    assert_equal [42, 1], execute.call('Could not resolve project :local_module', true).first(2)
    assert_equal [42, 1], execute.call('429 tests completed, 1 failed', true).first(2)
  end

  def test_simulator_uses_the_pr_intel_target_and_retains_its_check_name
    workflow = YAML.load_file(File.expand_path('../.github/workflows/ios-simulator-tests.yml', __dir__))
    job = workflow.fetch('jobs').fetch('ios-simulator')
    assert_equal 'iOS Simulator UIKit tests', workflow.fetch('name')
    assert_equal workflow.fetch('name'), job.fetch('name')
    intel = "github.event_name == 'pull_request' || inputs.intel == true || " \
            "github.run_attempt >= 3 && contains(github.workflow_ref, '/.github/workflows/post-merge-validation.yml@')"
    assert_equal "${{ (#{intel}) && 'macos-15-intel' || 'macos-15' }}", job.fetch('runs-on')
    assert_equal "${{ (#{intel}) && 'x86_64' || 'arm64' }}", job.fetch('env').fetch('SIMULATOR_ARCH')
    # The Intel seed on master writes the X64 cache that pull requests restore.
    seed = YAML.load_file(File.expand_path('../.github/workflows/ci-cache-seed.yml', __dir__)).fetch('jobs')
    assert_equal [true, true], %w[ios-simulator ios-simulator-intel].map { |name| seed.fetch(name).fetch('with').fetch('seed_only') }
    assert_equal true, seed.fetch('ios-simulator-intel').fetch('with').fetch('intel')
    refute seed.fetch('ios-simulator').fetch('with').key?('intel')
    steps = job.fetch('steps')
    target = steps.find { |step| step['name'] == 'Install the host Simulator Rust target' }.fetch('run')
    build = steps.find { |step| step['name'] == 'Build the Simulator tests once' }.fetch('run')
    assert_includes build, %q{ARCHS="$SIMULATOR_ARCH" -destination 'generic/platform=iOS Simulator'}
    File.write(File.join(@root, 'uname'), "#!/bin/bash\necho \"$HOST_ARCH\"\n", perm: 0o700)
    File.write(File.join(@root, 'mise'), "#!/bin/bash\necho \"$*\"\n", perm: 0o700)
    { 'x86_64' => 'x86_64-apple-ios', 'arm64' => 'aarch64-apple-ios-sim' }.each do |arch, triple|
      out, err, status = Open3.capture3({ 'PATH' => "#{@root}:#{ENV.fetch('PATH')}", 'HOST_ARCH' => arch,
        'SIMULATOR_ARCH' => arch }, 'bash', '-e', '-c', target)
      assert status.success?, err
      assert_equal "exec -- rustup target add #{triple}\n", out
    end
  end

  def test_physical_android_fixture_requires_explicit_input_instead_of_inherited_dispatch
    faber = YAML.load_file(File.expand_path('../.github/workflows/faber-integration.yml', __dir__))
    steps = faber.fetch('jobs').fetch('android-package').fetch('steps')
    fixture = steps.find { |step| step['id'] == 'device-fixture-apk' }
    assert_equal 'inputs.physical_fixture_apk == true', fixture.fetch('if')
    events = faber.fetch('on', faber[true])
    %w[workflow_call workflow_dispatch].each do |event|
      input = events.fetch(event).fetch('inputs').fetch('physical_fixture_apk')
      assert_equal 'boolean', input.fetch('type')
      assert_equal false, input.fetch('default')
    end
    refute steps.find { |step| step['id'] == 'main-ui-apk' }.key?('if')
    refute steps.find { |step| step['name'] == 'Run actual Piper inference in the packaged ARM64 app' }.key?('if')
    assert_includes fixture.fetch('run'), 'android_real_books_inference_test.dart'
    inference = steps.find { |step| step['name'] == 'Run actual Piper inference in the packaged ARM64 app' }
    # A floating emulator release broke the driver handoff (post-merge 44618870851); keep a verified build.
    assert_match(/\A\d{7,}\z/, inference.fetch('with').fetch('emulator-build').to_s)
    assert_equal '16740729', inference.fetch('with').fetch('emulator-build')
    retention = steps.find { |step| step['name'] == 'Retain the physical-device fixture APK and build identity' }
    assert_includes retention.fetch('if'), "steps.device-fixture-apk.outcome == 'success'"
  end

  def test_browser_runtime_has_an_independent_entrypoint_and_preserves_real_inference
    workflows = File.expand_path('../.github/workflows', __dir__)
    refute File.exist?(File.join(workflows, 'browser-runtime.yml')), 'The React browser runtime workflow was removed with web/'
    faber = YAML.load_file(File.join(workflows, 'faber-integration.yml'))
    refute faber.fetch('jobs').key?('browser-runtime')
    assert_equal './.github/workflows/rails-real-model.yml', faber.fetch('jobs').fetch('rails-browser-runtime').fetch('uses')
    rails = YAML.load_file(File.join(workflows, 'rails-real-model.yml'))
    triggers = rails['on'] || rails[true]
    assert triggers.key?('workflow_call')
    assert triggers.key?('workflow_dispatch')
    run = rails.fetch('jobs').values.flat_map { |job| job.fetch('steps') }.filter_map { |step| step['run'] }.join("\n")
    assert_includes run, 'rails:web:runtime-build'
    refute_includes run, 'web/scripts'
  end

  def test_android_and_desktop_setup_use_project_flutter_without_unpinned_composite_actions
    root = File.expand_path('..', __dir__)
    codeql = YAML.load_file(File.join(root, '.github/workflows/codeql.yml'))
    release = YAML.load_file(File.join(root, '.github/workflows/release-desktop.yml'))
    jobs = [codeql.fetch('jobs').fetch('java-kotlin'), release.fetch('jobs').fetch('android'),
            release.fetch('jobs').fetch('flutter-desktop')]
    assert_match(/^flutter = \{ version = "3\.47\.9", os = \["linux", "windows"\] \}$/, File.read(File.join(root, 'mise.toml')))
    jobs.each do |job|
      steps = job.fetch('steps')
      # The old pinned Flutter composite still expanded actions/cache@v5 before
      # any step ran, which violates the repository's full-SHA action policy.
      refute steps.any? { |step| step.fetch('uses', '').start_with?('subosito/flutter-action@') }
      setup = steps.find { |step| step.fetch('uses', '').start_with?('jdx/mise-action@') }
      refute_nil setup, 'the job installs the project toolchain through mise'
      assert_pinned_action 'jdx/mise-action', setup.fetch('uses')
      refute_equal false, setup.fetch('with').fetch('install', true)
      build = steps.find { |step| %w[Build\ Android\ app Build\ APK\ (release) Build].include?(step['name']) }
      job_scope = job.fetch('env', {}).fetch('MISE_ENABLE_TOOLS', '')
      matrix_scopes = if job_scope == '${{ matrix.tools }}'
                        matrix = job.fetch('strategy').fetch('matrix').fetch('include')
                        by_target = matrix.to_h { |entry| [entry.fetch('target'), entry.fetch('tools').split(',')] }
                        assert_equal %w[flutter rust], by_target.fetch('linux')
                        assert_equal ['flutter'], by_target.fetch('windows')
                        by_target.values
                      else
                        [job_scope.split(',')]
                      end
      [setup, build].each do |step|
        override = step.fetch('env', {})['MISE_ENABLE_TOOLS']
        scopes = override ? [override.split(',')] : matrix_scopes
        scopes.each { |tools| assert_includes tools, 'flutter', step.fetch('name') }
      end
      assert_operator steps.index(setup), :<, steps.index(build)
    end
  end

  def test_scoped_pr_host_contract_budget_is_ten_minutes_with_parallel_runtime_jobs
    jobs = @workflow.fetch('jobs')
    assert_equal 2, jobs.fetch('changes').fetch('timeout-minutes')
    assert_equal 7, jobs.fetch('production-packaging-guard').fetch('timeout-minutes')
    assert_equal 1, jobs.fetch('pr-gate').fetch('timeout-minutes')
    { 'rust' => 7, 'flutter' => 12 }.each do |name, minutes|
      assert_equal "${{ inputs.full_validation == true && 30 || #{minutes} }}", jobs.fetch(name).fetch('timeout-minutes')
      assert_includes jobs.fetch(name).fetch('needs'), 'changes'
      refute_includes jobs.fetch(name).fetch('needs'), 'production-packaging-guard'
    end
    assert_equal 10, jobs.fetch('changes').fetch('timeout-minutes') +
                     jobs.fetch('production-packaging-guard').fetch('timeout-minutes') +
                     jobs.fetch('pr-gate').fetch('timeout-minutes')
  end

  def test_workflows_never_compare_boolean_inputs_with_not_equal_false
    # In GitHub Actions expressions, null != false is false (both coerce to 0), so
    # pull_request and schedule runs silently skip jobs guarded by `inputs.x != false`.
    Dir.glob(File.expand_path('../.github/workflows/*.yml', __dir__)).each do |path|
      refute_match(/inputs\.[a-zA-Z0-9_-]+\s*!=\s*false/, File.read(path),
        "#{File.basename(path)} must use format('{0}', inputs.<name>) != 'false'")
    end
    assert_equal "needs.changes.outputs.ios_simulator == 'true' && format('{0}', inputs.ios_simulator) != 'false'",
      @workflow.fetch('jobs').fetch('ios-simulator').fetch('if')
    assert_equal "${{ format('{0}', inputs.ios_simulator) != 'false' }}",
      @workflow.fetch('jobs').fetch('pr-gate').fetch('steps').first.fetch('env').fetch('IOS_SIMULATOR_ENABLED')
  end
end

require_relative "ci_native_artifact_cases"

require_relative "ci_flutter_android_cases"
