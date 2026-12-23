# frozen_string_literal: true

require 'minitest/autorun'
require 'yaml'
require 'json'
require 'tmpdir'
require 'open3'
require 'rbconfig'

# Executes the actual retry step against a fake gh; no service calls.
class RunnerAcquisitionRetryTest < Minitest::Test
  ROOT = File.expand_path('..', __dir__)
  MARKER = 'The job was not acquired by Runner of type hosted even after multiple attempts'
  HEAD = 'a' * 40
  FABER_ARM = 'faber / Faber macOS preferences and installation (arm64)'

  def setup
    @workflow = YAML.load_file(File.join(ROOT, '.github/workflows/runner-acquisition-retry.yml'))
    @root = Dir.mktmpdir('runner-retry-')
    @log = File.join(@root, 'gh.log')
    File.write(File.join(@root, 'gh'), <<~RUBY)
      #!#{RbConfig.ruby}
      require 'json'
      File.open(ENV.fetch('GH_LOG'), 'a') { |file| file.puts ARGV.join(' ') }
      if ARGV.first(2) == %w[run rerun]
        if ENV['RERUN_ERROR']
          warn ENV['RERUN_ERROR']
          exit 1
        end
        exit 0
      end
      exit 0 if ARGV.first(2) == %w[workflow run]
      endpoint = ARGV.find { |argument| argument.start_with?('repos/') }.sub(/\\?.*/, '')
      fixture = JSON.parse(File.read(ENV.fetch('GH_FIXTURE')))
      value = fixture.fetch(endpoint)
      if value.is_a?(Array)
        value = value.size > 1 ? value.shift : value.first
        File.write(ENV.fetch('GH_FIXTURE'), JSON.generate(fixture))
      end
      print value
    RUBY
    File.write(File.join(@root, 'sleep'), "#!/bin/sh\nexit 0\n")
    File.chmod(0o700, File.join(@root, 'gh'), File.join(@root, 'sleep'))
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def job
    @workflow.fetch('jobs').fetch('retry')
  end

  def execute(jobs:, annotations: {}, attempt: 1, event: 'pull_request', current: HEAD, pr: '7', rerun_error: nil,
              path: '.github/workflows/ci.yml', branch: 'master', event_attempt: attempt, dispatched: false,
              statuses: ['completed'], run_id: '9')
    runs = statuses.map do |status|
      JSON.generate('run_attempt' => attempt, 'status' => status, 'path' => path, 'head_branch' => branch,
                    'head_sha' => HEAD, 'event' => event)
    end
    fixture = {
      'repos/o/r/actions/runs/9' => runs,
      'repos/o/r/pulls/7' => current,
      'repos/o/r/commits/master' => current,
      "repos/o/r/actions/runs/9/attempts/#{attempt}/jobs" => jobs.map { |id, name| "#{id}\t#{name}\n" }.join
    }
    annotations.each { |id, messages| fixture["repos/o/r/check-runs/#{id}/annotations"] = messages.join("\n") }
    File.write(File.join(@root, 'fixture.json'), JSON.generate(fixture))
    File.write(@log, '')
    environment = { 'PATH' => "#{@root}:#{ENV.fetch('PATH')}", 'GH_LOG' => @log,
      'GH_FIXTURE' => File.join(@root, 'fixture.json'), 'REPO' => 'o/r', 'RUN_ID' => run_id,
      'DISPATCHED' => dispatched.to_s, 'HEAD_SHA' => dispatched ? '' : HEAD,
      'RUN_EVENT' => dispatched ? '' : event, 'PR_NUMBER' => dispatched ? '' : pr, 'RUN_ATTEMPT' => event_attempt.to_s }
    environment['RERUN_ERROR'] = rerun_error if rerun_error
    @out, @err, @status = Open3.capture3(environment, 'bash', '-c', job.fetch('steps').first.fetch('run'))
    assert @status.success?, @err unless rerun_error
    File.readlines(@log, chomp: true)
  end

  def rerun?(calls)
    calls.include?('run rerun 9 --failed --repo o/r')
  end

  def fallback?(calls)
    calls.any? { |call| call.start_with?('workflow run faber-integration.yml ') }
  end

  def test_exhausted_faber_arm_runner_dispatches_intel_for_the_same_master_head
    options = { jobs: { 1 => FABER_ARM, 2 => 'Validated merged source' }, annotations: { 1 => [MARKER] },
      path: '.github/workflows/post-merge-validation.yml', event: 'workflow_dispatch', dispatched: true }
    calls = execute(**options, attempt: 2)
    assert rerun?(calls)
    refute fallback?(calls)
    calls = execute(**options, attempt: 3)
    refute rerun?(calls)
    assert_includes calls, "workflow run faber-integration.yml --repo o/r --ref master -f intel_only=true -f fallback_sha=#{HEAD}"
    assert_includes @out, '::notice::'
    assert_includes @out, 'arm64 was replaced by Intel'
    refute fallback?(execute(**options, attempt: 3, event_attempt: 2))
    refute fallback?(execute(**options, attempt: 3, current: 'b' * 40))
    refute fallback?(execute(**options, attempt: 3, branch: 'feature'))
    refute fallback?(execute(**options, attempt: 3, path: '.github/workflows/ci.yml'))
    refute fallback?(execute(**options, attempt: 3, annotations: { 1 => ['Process completed with exit code 1.'] }))
    refute fallback?(execute(**options, attempt: 3, jobs: { 1 => FABER_ARM.sub('arm64', 'x86_64') }))
  end

  def test_intel_fallback_rejects_a_dispatch_that_resolved_to_a_different_sha
    faber = YAML.load_file(File.join(ROOT, '.github/workflows/faber-integration.yml'))
    preflight = faber.fetch('jobs').fetch('macos-preferences').fetch('steps').first
    assert_equal "inputs.fallback_sha != ''", preflight.fetch('if')
    assert_equal "${{ inputs.fallback_sha }}", preflight.fetch('env').fetch('FALLBACK_SHA')
    env = { 'GITHUB_REF' => 'refs/heads/master', 'GITHUB_SHA' => HEAD, 'FALLBACK_SHA' => HEAD, 'EXPECTED_ARCH' => 'x86_64' }
    assert Open3.capture3(env, 'bash', '-e', '-c', preflight.fetch('run')).last.success?
    out, _, status = Open3.capture3(env.merge('GITHUB_SHA' => 'b' * 40), 'bash', '-e', '-c', preflight.fetch('run'))
    refute status.success?
    assert_includes out, "::error::Intel fallback must validate post-merge master at #{HEAD}"
  end

  # GitHub creates no workflow_run event when a run dispatched with GITHUB_TOKEN completes, so
  # post-merge validation (run 51427393840) was never retried until it asked for it itself.
  def test_failed_post_merge_validation_starts_its_own_retry
    post = YAML.load_file(File.join(ROOT, '.github/workflows/post-merge-validation.yml'))
    starter = post.fetch('jobs').fetch('runner-retry')
    assert_equal %w[publication validated], starter.fetch('needs'), 'every other job has ended'
    assert_equal "!cancelled() && needs.validated.result != 'success' && github.ref == 'refs/heads/master'", starter.fetch('if')
    assert_equal({ 'actions' => 'write' }, starter.fetch('permissions'))
    step = starter.fetch('steps').fetch(0)
    File.write(@log, '')
    environment = { 'PATH' => "#{@root}:#{ENV.fetch('PATH')}", 'GH_LOG' => @log, 'GITHUB_REPOSITORY' => 'o/r',
      'VALIDATION_RUN' => '9', 'VALIDATION_ATTEMPT' => '2' }
    _, err, status = Open3.capture3(environment, 'bash', '-e', '-c', step.fetch('run'))
    assert status.success?, err
    assert_equal ['workflow run runner-acquisition-retry.yml --repo o/r --ref master -f run_id=9 -f run_attempt=2'],
                 File.readlines(@log, chomp: true)
    assert_equal ['${{ github.run_id }}', '${{ github.run_attempt }}'],
                 step.fetch('env').values_at('VALIDATION_RUN', 'VALIDATION_ATTEMPT')
    inputs = @workflow.fetch('on', @workflow[true]).fetch('workflow_dispatch').fetch('inputs')
    assert_equal %w[run_attempt run_id], inputs.keys.sort
    assert(inputs.values.all? { |input| input.fetch('required') })
    assert_equal 'runner-acquisition-retry-${{ github.event.workflow_run.id || inputs.run_id }}',
                 @workflow.fetch('concurrency').fetch('group')
  end

  def test_dispatched_retry_waits_for_the_validation_that_asked_for_it
    options = { jobs: { 1 => 'ci / Rust' }, annotations: { 1 => [MARKER] }, dispatched: true, event: 'workflow_dispatch',
      path: '.github/workflows/post-merge-validation.yml' }
    assert rerun?(execute(**options, statuses: %w[in_progress in_progress completed]))
    refute rerun?(execute(**options, current: 'b' * 40)), 'a superseded head is left alone'
    refute rerun?(execute(**options, attempt: 2, event_attempt: 1)), 'a newer attempt already started'
    assert_raises(Minitest::Assertion, 'a run that never completes fails the retry') do
      execute(**options, statuses: ['in_progress'])
    end
  end

  def test_dispatch_inputs_only_reach_master_post_merge_validation
    options = { jobs: { 1 => 'ci / Rust' }, annotations: { 1 => [MARKER] }, dispatched: true, event: 'workflow_dispatch',
      path: '.github/workflows/post-merge-validation.yml' }
    [{ path: '.github/workflows/ci.yml' }, { branch: 'feature' }].each do |patch|
      refute rerun?(execute(**options, **patch))
    end
    assert_raises(Minitest::Assertion) { execute(**options, run_id: '9/../../pulls/7') }
  end

  # Runs 51427393840 (macos-15) and 51436242934 (macos-15-intel): the Simulator job alone got no
  # runner. The last automatic re-run of post-merge validation moves it to the other pool.
  def test_ios_simulator_falls_back_to_intel_on_the_third_post_merge_attempt
    job = YAML.load_file(File.join(ROOT, '.github/workflows/ios-simulator-tests.yml')).fetch('jobs').fetch('ios-simulator')
    post = 'o/r/.github/workflows/post-merge-validation.yml@refs/heads/master'
    seed = 'o/r/.github/workflows/ios-rust-cache-seed.yml@refs/heads/master'
    expressions = [job.fetch('runs-on'), job.fetch('timeout-minutes'),
                   *job.fetch('env').values_at('MISE_ENABLE_TOOLS', 'SIMULATOR_ARCH')]
    arm64 = ['macos-15', 45, 'rust,ruby', 'arm64']
    intel = ['macos-15-intel', 75, 'rust', 'x86_64']
    [[arm64, { attempt: '1', ref: post }], [arm64, { attempt: '2', ref: post }], [intel, { attempt: '3', ref: post }],
     [arm64, { attempt: '3', ref: seed }], [intel, { event: 'pull_request' }], [intel, { input: true }]].each do |expected, context|
      assert_equal expected, expressions.map { |expression| evaluate(expression, **context) }, context.to_s
    end
  end

  # GitHub's && and || return operands as Ruby's do for the non-empty strings used here.
  def evaluate(expression, attempt: '1', ref: 'o/r/.github/workflows/ci.yml@refs/heads/x', event: 'workflow_dispatch', input: false)
    source = expression[/\A\$\{\{(.*)\}\}\z/m, 1]
      .gsub(/contains\(github\.workflow_ref, ('[^']*')\)/) { ref.include?(Regexp.last_match(1)[1..-2]).to_s }
      .gsub('github.event_name', event.inspect).gsub('github.run_attempt >= 3', (attempt.to_i >= 3).to_s)
      .gsub('inputs.intel', input.to_s)
    eval(source) # rubocop:disable Security/Eval -- repository-owned expression
  end

  def test_trigger_is_bounded_to_two_attempts_of_failed_gate_runs_with_minimal_permissions
    events = @workflow.fetch('on', @workflow[true])
    assert_equal({ 'workflows' => ['CI', 'CodeQL', 'CodeQL Swift', 'Publish prebuilt converter FFI'], 'types' => ['completed'] }, events.fetch('workflow_run'))
    assert_equal({}, @workflow.fetch('permissions'))
    assert_equal({ 'actions' => 'write', 'checks' => 'read', 'contents' => 'read', 'pull-requests' => 'read' }, job.fetch('permissions'))
    assert_includes job.fetch('if'), "github.event_name == 'workflow_dispatch' ||"
    assert_includes job.fetch('if'), 'github.event.workflow_run.run_attempt < 3'
    # Observed on PR #1188: an unacquired macOS job ends as cancelled, not failed.
    assert_includes job.fetch('steps').first.fetch('run'), 'select(.conclusion == "failure" or .conclusion == "cancelled")'
    assert_equal 5, job.fetch('timeout-minutes')
    refute job.fetch('steps').any? { |step| step.key?('uses') }, 'No checkout or third-party code runs with actions: write'
  end

  def test_reruns_only_when_every_non_aggregate_failure_never_acquired_a_runner
    calls = execute(jobs: { 1 => 'Rust', 2 => 'PR gate' }, annotations: { 1 => [MARKER] })
    assert rerun?(calls)
    calls = execute(jobs: { 1 => 'Rust', 3 => 'Apple app tests / Faber macOS (arm64)', 2 => 'PR gate' },
      annotations: { 1 => [MARKER], 3 => ['Process completed with exit code 1.'] })
    refute rerun?(calls), 'A real failure must not be retried'
    calls = execute(jobs: { 2 => 'PR gate' }, annotations: {})
    refute rerun?(calls), 'An aggregate failure alone is not a runner failure'
    calls = execute(jobs: { 1 => 'Rust' }, annotations: { 1 => ['Due to capacity constraints, jobs may queue longer.'] })
    refute rerun?(calls)
  end

  # Post-merge validation calls CI, so its gate is reported as "ci / PR gate".
  def test_called_workflow_aggregates_are_recognized_by_their_job_name
    calls = execute(jobs: { 1 => 'native / Mac storage, lease and native host regressions', 2 => 'ci / PR gate', 3 => 'Validated merged source' },
      annotations: { 1 => [MARKER], 2 => ['Process completed with exit code 1.'] }, event: 'push')
    assert rerun?(calls)
    calls = execute(jobs: { 1 => 'ci / Rust', 2 => 'ci / PR gate flaky' }, annotations: { 1 => [MARKER], 2 => ['Process completed with exit code 1.'] }, event: 'push')
    refute rerun?(calls), 'Only the exact aggregate job name is exempt'
    calls = execute(jobs: { 1 => 'ci / Rust', 2 => 'faber / PR gate' },
      annotations: { 1 => [MARKER], 2 => ['Process completed with exit code 1.'] }, event: 'push')
    refute rerun?(calls), 'Another workflow job sharing the gate name is a real failure'
  end

  def test_superseded_heads_and_already_retried_runs_are_left_unchanged
    jobs = { 1 => 'Rust' }
    annotations = { 1 => [MARKER] }
    assert rerun?(execute(jobs: jobs, annotations: annotations, attempt: 2)), 'a second unacquired runner is retried once more'
    refute rerun?(execute(jobs: jobs, annotations: annotations, attempt: 3))
    refute rerun?(execute(jobs: jobs, annotations: annotations, current: 'b' * 40))
    refute rerun?(execute(jobs: jobs, annotations: annotations, pr: ''))
    assert rerun?(execute(jobs: jobs, annotations: annotations, event: 'workflow_dispatch'))
    refute rerun?(execute(jobs: jobs, annotations: annotations, event: 'push', current: 'b' * 40))
  end

  # CodeQL never cancels a run for a newer head (cancel-in-progress: false), so a master that
  # moved on while it ran is no reason to leave an unacquired runner alone.
  def test_codeql_on_master_is_retried_even_when_its_head_was_superseded
    codeql = { path: '.github/workflows/codeql.yml', branch: 'master', event: 'schedule', current: 'b' * 40 }
    swift = { 1 => 'Analyze (swift) / macos-15', 2 => 'Analyze (swift) / ios' }
    assert rerun?(execute(jobs: swift, annotations: { 1 => [MARKER], 2 => [MARKER] }, **codeql))
    assert rerun?(execute(jobs: swift, annotations: { 1 => [MARKER], 2 => [MARKER] }, **codeql, path: '.github/workflows/codeql-swift.yml'))
    refute rerun?(execute(jobs: swift, annotations: { 1 => [MARKER], 2 => ['Process completed with exit code 1.'] }, **codeql)),
           'A real CodeQL failure must not be retried'
    refute rerun?(execute(jobs: swift, annotations: { 1 => [MARKER] }, attempt: 3, **codeql))
    refute rerun?(execute(jobs: swift, annotations: { 1 => [MARKER] }, **codeql, branch: 'feature')),
           'Only the master CodeQL run skips the head guard'
    refute rerun?(execute(jobs: swift, annotations: { 1 => [MARKER] }, **codeql, event: 'pull_request')),
           'A pull request run keeps the guard'
    refute rerun?(execute(jobs: swift, annotations: { 1 => [MARKER] }, **codeql, path: '.github/workflows/codeql-other.yml'))
  end

  def test_prebuilt_ffi_publication_is_retried_on_its_current_head_only
    ffi = { path: '.github/workflows/ffi-prebuilt.yml', branch: 'master', event: 'push' }
    jobs = { 1 => 'Build prebuilt FFI' }
    assert rerun?(execute(jobs: jobs, annotations: { 1 => [MARKER] }, **ffi))
    refute rerun?(execute(jobs: jobs, annotations: { 1 => [MARKER] }, **ffi, current: 'b' * 40))
  end

  def test_a_rerun_that_raced_another_one_is_a_logged_no_op_but_other_errors_stay_fatal
    jobs = [[1, 'build']]
    annotations = { 1 => [MARKER] }
    execute(jobs: jobs, annotations: annotations,
            rerun_error: 'run 9 cannot be rerun; This workflow is already running')
    assert @status.success?, @err
    assert_includes @out, 'already running'
    execute(jobs: jobs, annotations: annotations, rerun_error: 'HTTP 500: server error')
    refute @status.success?, 'any other rerun error must fail the step'
  end
end
