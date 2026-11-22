# frozen_string_literal: true

require_relative "test_helper"

# The contract between dev/workspace (run at a project root such as
# robot_lab_project/) and the per-repo dev/*.loki tasks each component
# imports. The workspace drives components by shelling out to
# `asgard <task>` inside them, so every task it names must exist there.
class WorkspaceIntegrationTest < Minitest::Test
  include LokiProcess
  include WorkspaceFixture
  extend LokiProcess
  extend WorkspaceFixture

  # Workspace tasks that deliberately share a name with a per-repo task:
  # the project-level one dispatches to the component-level one.
  DISPATCHERS = %w[push pull fetch].freeze

  # rails/dev.loki's `dev` group (dev up/down/status) runs inside one Rails
  # app; ws_sync's `dev` switches a whole workspace to Gemfile.local. They
  # only clash in a .loki that imports both, which neither layout does.
  KNOWN_OVERLAPS = %w[dev].freeze

  # A project with build_project's defaults, built and loaded once. The
  # tests that use it only read it.
  def self.default_project
    @default_project ||= build_project(WorkspaceFixture.suite_tmpdir)
  end

  def self.project_class_vars
    @project_class_vars ||= loki_definitions([File.join(default_project, ".loki")], dir: default_project)["class_vars"]
  end

  def default_project = self.class.default_project

  def workspace_sources = DevFiles.workspace.to_h { [it, File.read(it)] }

  # [match, file] for every first capture of +pattern+ in the workspace files.
  def workspace_refs(pattern)
    workspace_sources.flat_map do |path, src|
      src.scan(pattern).flatten.map { [it, DevFiles.relative(path)] }
    end
  end

  def dev_component_commands
    @dev_component_commands ||= loki_definitions(DevFiles.top_level)["commands"]
  end

  # Shell-outs only: `cd repo && asgard build` or run_across_repos("asgard test_check"),
  # not advice to the user such as "Run `asgard paths` to verify".
  def test_every_asgard_task_the_workspace_shells_out_to_exists_in_dev
    called  = workspace_refs(/(?:&&\s*|\(\s*["'])asgard\s+([a-z_]+)/)
    missing = called.reject { dev_component_commands.include?(it.first) }

    refute_empty called, "found no asgard shell-outs; has the shell-out idiom changed?"
    assert_empty missing, "workspace shells out to tasks no dev/*.loki defines: #{missing.inspect}"
  end

  def test_every_task_the_workspace_runs_in_each_component_exists_in_dev
    called  = workspace_refs(/in_each\("([a-z_]+)"/)
    missing = called.reject { dev_component_commands.include?(it.first) }

    refute_empty called, "found no in_each dispatches; has the dispatch idiom changed?"
    assert_empty missing, "workspace runs in_each tasks no dev/*.loki defines: #{missing.inspect}"
  end

  def test_workspace_commands_only_shadow_dev_commands_on_purpose
    workspace = loki_definitions(DevFiles.workspace)["commands"]
    others    = loki_definitions(DevFiles.top_level)["commands"] +
                DevFiles.rails.flat_map { loki_definitions([it])["commands"] } +
                DevFiles.client.flat_map { loki_definitions([it])["commands"] }
    overlap   = (workspace & others) - DISPATCHERS - KNOWN_OVERLAPS

    refute_empty workspace, "loaded no workspace commands"
    assert_empty overlap, "workspace tasks that silently replace a dev task of the same name: #{overlap.inspect}"
  end

  # The workspace reads two kinds of class variable: the ones ws_repos
  # discovers from the filesystem, and @@apps/@@libs, which each project's
  # own .loki defines to say which components are which. Loaded as a whole
  # project, every one must be defined.
  def test_every_class_variable_the_workspace_reads_is_defined_in_a_project
    read      = workspace_refs(/(@@[a-z_]+)/).uniq
    defined   = self.class.project_class_vars.keys
    undefined = read.reject { defined.include?(it.first) }

    refute_empty read, "found no class variables in the workspace; has the scan broken?"
    assert_empty undefined, "workspace reads class variables the project does not define: #{undefined.inspect}"
  end

  def test_project_component_lists
    vars = self.class.project_class_vars

    assert_equal %w[acme acme-bar acme-foo acme_cli acme_site], vars["@@repos"]
    assert_equal %w[acme acme-bar acme-foo acme_cli], vars["@@gems"]
    assert_equal "acme", vars["@@core"]
    assert_equal %w[acme-bar acme-foo], vars["@@extensions"]
    assert_equal %w[acme_cli acme_site], vars["@@apps"]
    assert_equal %w[acme acme-bar acme-foo], vars["@@libs"]
  end

  def test_list_tasks_print_the_project_component_lists
    assert_equal "acme\nacme-bar\nacme-foo\nacme_cli\n", run_asgard(default_project, "list_gems").first
    assert_equal "acme\nacme-bar\nacme-foo\n", run_asgard(default_project, "list_libs").first
    assert_equal "acme_cli\nacme_site\n", run_asgard(default_project, "list_apps").first
  end

  def test_a_project_that_names_no_apps_treats_every_gem_as_a_library
    Dir.mktmpdir do |root|
      build_project(root, apps: nil)

      libs, libs_err, libs_status = run_asgard(root, "list_libs")
      apps, apps_err, apps_status = run_asgard(root, "list_apps")

      assert libs_status.success?, libs_err
      assert apps_status.success?, apps_err
      assert_equal "acme\nacme-bar\nacme-foo\nacme_cli\n", libs
      assert_equal "\n", apps
    end
  end

  def test_each_app_and_each_lib_run_in_their_own_components
    apps, apps_err, apps_status = run_asgard(default_project, "each_app", "basename $PWD")
    libs, libs_err, libs_status = run_asgard(default_project, "each_lib", "basename $PWD")

    assert apps_status.success?, apps_err
    assert libs_status.success?, libs_err
    assert_equal %w[acme_cli acme_site], apps.lines.map(&:strip).grep_v(/──|\A\z/)
    assert_equal %w[acme acme-bar acme-foo], libs.lines.map(&:strip).grep_v(/──|\A\z/)
  end

  # End to end: a project-level `asgard fetch` runs each component's own
  # `fetch` and reports the ones that have none.
  def test_in_each_runs_the_component_task_and_skips_repos_without_it
    Dir.mktmpdir do |root|
      build_project(root, components: {
                      "acme_site" => { ".loki" => %(class Tasks\n  desc "x"\n  def other = nil\nend\n) }
                    })

      out, err, status = run_asgard(root, "fetch")

      assert status.success?, err
      %w[acme acme-bar acme-foo acme_cli].each { assert_match(/^#{it}-fetched$/, out) }
      assert_match(/acme_site.*\n.*skipped.*no 'fetch' task/, out)
    end
  end
end
