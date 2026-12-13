# frozen_string_literal: true

require "optparse"
require "fileutils"
require "rbconfig"
require_relative "run_steps"

module HostChecks
  SUITES = %w[test_onnxruntime_simulator_jobs.rb test_simulator_test_backend.rb test_simulator_cli.rb test_simulator_backend.rb test_simulator_resources.rb test_simulator_session.rb
              test_mise_task_bodies.rb test_release_desktop_workflow.rb test_verify_android_release_signature.rb test_stage_native_notices.rb test_check_flutter_licenses.rb test_hook_task_routing.rb test_run_steps.rb test_scoped_git_index.rb test_mac_build_budget.rb test_xcode_build_paths.rb
              test_native_job.rb test_native_job_host_notes.rb test_native_lease_holders.rb test_host_load.rb test_native_flight_recorder.rb
              test_native_task_wiring.rb test_heavy_task_wiring.rb test_native_entrypoint_safety.rb test_update_instruction.rb
              test_git_hygiene.rb test_single_installed_app.rb test_run_host_checks.rb test_xcresult_job.rb test_linux_app_launcher.rb check_app_icons.rb
              test_agent_collaboration.mjs test_install_agent_collaboration.mjs
              test_collaboration_doctor.mjs test_revalidate_collaboration.mjs].freeze

  def self.suite_argv(path)
    case File.extname(path)
    when ".rb" then [RbConfig.ruby, path]
    when ".mjs" then ["node", "--test", path]
    else raise ArgumentError, "Unsupported host suite: #{path}"
    end
  end

  def self.run(arguments)
    suites = []
    output = nil
    parser = OptionParser.new do |options|
      options.banner = "Usage: run_host_checks.rb [--suite FILE] [--output NEW_DIRECTORY]"
      options.on("--suite FILE") { |path| suites << File.expand_path(path) }
      options.on("--output NEW_DIRECTORY") { |path| output = File.expand_path(path) }
    end
    parser.parse!(arguments)
    raise ArgumentError, "Unexpected arguments" unless arguments.empty?
    root = File.expand_path("..", __dir__)
    suites = SUITES.map { |name| File.join(__dir__, name) } if suites.empty?
    raise ArgumentError, "Every selected suite must exist" unless suites.all? { |path| File.file?(path) }
    unless output
      parent = File.join(root, ".reports", "host-workflow")
      FileUtils.mkdir_p(parent)
      output = File.join(parent, "#{Time.now.utc.strftime('%Y%m%dT%H%M%S')}-#{Process.pid}")
    end
    # The plan is retained alongside logs, so each result can be reproduced.
    plan = { "cwd" => root, "steps" => suites.map { |path| { "name" => File.basename(path), "argv" => suite_argv(path) } } }
    Dir.mkdir(output, 0o700)
    plan_path = File.join(output, "plan.json")
    File.write(plan_path, JSON.pretty_generate(plan) + "\n")
    puts "Host workflow evidence: #{output}"
    RunSteps.run(plan_path, File.join(output, "results"))
  rescue OptionParser::ParseError, ArgumentError, SystemCallError => error
    warn error.message
    2
  end
end

if $PROGRAM_NAME == __FILE__
  # The complete suite list is one heavy job on this Mac; selected suites stay light.
  if ARGV.none? { |argument| argument == "--suite" || argument.start_with?("--suite=") }
    require_relative "native_job"
    NativeJob.heavy_entrypoint(__FILE__, ARGV)
  end
  exit HostChecks.run(ARGV)
end
