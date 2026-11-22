# frozen_string_literal: true

# Shared support for the dev repo's test suite.
#
# Two ways a test reaches a .loki file:
#
# * LokiProcess runs real asgard (or a bare Ruby that loads asgard) in its own
#   process. Use it for anything that depends on load-time state: the
#   `@@repos ||= Dir.children(".")` style class variables, which file wins
#   when two define the same task, exit statuses.
# * LokiInProcess loads files into this process's Tasks class once, for
#   calling no_commands helpers directly with explicit arguments.

require "minitest/autorun"
require "asgard"
require "debug_me"
require "fileutils"
require "json"
require "open3"
require "prism"
require "tmpdir"

Minitest::Test.include DebugMe

DEV_ROOT       = File.expand_path("..", __dir__)
WORKSPACE_ROOT = File.join(DEV_ROOT, "workspace")

module DevFiles
  module_function

  # Top-level task files, the set dev/.loki imports.
  def top_level  = Dir.glob(File.join(DEV_ROOT, "*.loki"))

  # The opt-in subdirectories dev/.loki does not reach.
  def rails      = Dir.glob(File.join(DEV_ROOT, "rails", "*.loki"))
  def client     = Dir.glob(File.join(DEV_ROOT, "client", "*.loki"))
  def workspace  = Dir.glob(File.join(WORKSPACE_ROOT, "ws_*.loki"))

  # Every .loki in the repo, dot-files included.
  def all = Dir.glob(File.join(DEV_ROOT, "**", "{*.loki,.loki}"), File::FNM_DOTMATCH)

  def relative(path) = path.delete_prefix("#{DEV_ROOT}/")
end

module LokiProcess
  ASGARD_BIN = Gem.bin_path("asgard", "asgard")

  # Runs bin/asgard with +argv+ in +dir+. Returns [stdout, stderr, status].
  def run_asgard(dir, *argv, env: {})
    out, err, status = Open3.capture3({ "ASGARD_TRACE" => nil }.merge(env),
                                      Gem.ruby, "-W0", ASGARD_BIN, *argv,
                                      chdir: dir, stdin_data: "")
    [out.force_encoding(Encoding::UTF_8), err.force_encoding(Encoding::UTF_8), status]
  end

  # Loads +files+ (in order) into a fresh process from +dir+ and returns what
  # they defined: { "commands" => [...], "methods" => [...], "class_vars" => {...} }.
  # Raises with the child's stderr when the load fails.
  def loki_definitions(files, dir: DEV_ROOT)
    script = <<~RUBY
      require "asgard"
      require "json"
      cmds  = Tasks.all_commands.keys
      meths = Tasks.instance_methods(false) + Tasks.private_instance_methods(false)
      cvars = Tasks.class_variables
      ARGV.each { |f| $LOADED_FEATURES << f; load f }
      Tasks.validate_deps!
      vars = (Tasks.class_variables - cvars).to_h do |v|
        value = Tasks.class_variable_get(v)
        [v.to_s, value.is_a?(Array) || value.is_a?(String) || value.nil? ? value : value.inspect]
      end
      print JSON.generate(
        "commands"   => Tasks.all_commands.keys - cmds,
        "methods"    => ((Tasks.instance_methods(false) + Tasks.private_instance_methods(false)) - meths).map(&:to_s),
        "class_vars" => vars)
    RUBY
    out, err, status = Open3.capture3(Gem.ruby, "-W0", "-e", script, *files, chdir: dir)
    raise "loading #{files.map { DevFiles.relative(it) }.join(', ')} failed:\n#{err}" unless status.success?

    JSON.parse(out)
  end
end

# Builds throwaway workspaces shaped like projects/robot_lab_project: a
# directory of component git repos, some of them gems.
module WorkspaceFixture
  # A temp dir that lives until the run ends, for a read-only fixture that
  # several tests share. Removed after the last test.
  def self.suite_tmpdir
    dir = Dir.mktmpdir
    Minitest.after_run { FileUtils.rm_rf(dir) }
    dir
  end

  # +repos+ maps a repo name to a hash of relative file path => contents.
  # Every repo gets a .git directory so ws_repos counts it.
  def build_workspace(root, repos)
    repos.each do |name, files|
      FileUtils.mkdir_p(File.join(root, name, ".git"))
      files.each do |path, body|
        full = File.join(root, name, path)
        FileUtils.mkdir_p(File.dirname(full))
        File.write(full, body)
      end
    end
    root
  end

  def gemspec(name, depends_on: nil)
    dep = depends_on ? %(  s.add_dependency "#{depends_on}"\n) : ""
    <<~RUBY
      Gem::Specification.new do |s|
        s.name    = "#{name}"
        s.version = "0.0.0"
        s.summary = "fixture"
        s.authors = ["fixture"]
      #{dep}end
    RUBY
  end

  def version_rb(mod, version) = %(module #{mod}\n  VERSION = "#{version}"\nend\n)

  # A project .loki that pulls in dev/workspace the way the real projects do
  # (`import_up "dev/workspace/.loki"`), by absolute path since a temp dir has
  # no dev/ above it. +extra+ is the project's own code after the import.
  def workspace_project_loki(extra = "")
    <<~RUBY
      import #{File.join(Asgard.glob_escape(WORKSPACE_ROOT), '.loki').inspect}
      #{extra}
    RUBY
  end

  # The project's own share of the contract: ws_repos discovers the repos,
  # gems, core and extensions, and the project names which components are
  # applications (@@apps) and which are libraries (@@libs).
  def project_component_lists(apps)
    <<~RUBY
      class Tasks
        @@apps ||= #{apps.inspect}.freeze
        @@libs ||= @@gems.reject { @@apps.include?(it) }.freeze
      end
    RUBY
  end

  PROJECT_APPS = %w[acme_cli acme_site].freeze

  # A project shaped like projects/sqa_project, written into +root+:
  #
  #   acme       core gem
  #   acme-foo   extension (named acme-*, depends on acme)
  #   acme-bar   extension
  #   acme_cli   application that ships as a gem and depends on acme
  #   acme_site  application with no gemspec
  #   notes/     a plain directory, not a component
  #
  # Each component has a .loki with a `fetch` task, standing in for the
  # repo_dev.loki -> dev/*.loki chain. +components+ adds or replaces repos;
  # apps: nil leaves @@apps/@@libs out of the project .loki.
  def build_project(root, components: {}, apps: PROJECT_APPS)
    fetch_loki = ->(name) { %(class Tasks\n  desc "fetch"\n  def fetch = print("#{name}-fetched\\n")\nend\n) }
    repos = {
      "acme"      => { "acme.gemspec" => gemspec("acme"), "lib/acme/version.rb" => version_rb("Acme", "1.0.0") },
      "acme-foo"  => { "acme-foo.gemspec" => gemspec("acme-foo", depends_on: "acme"),
                       "lib/acme/foo/version.rb" => version_rb("Acme::Foo", "1.0.0") },
      "acme-bar"  => { "acme-bar.gemspec" => gemspec("acme-bar", depends_on: "acme"),
                       "lib/acme/bar/version.rb" => version_rb("Acme::Bar", "1.0.0") },
      "acme_cli"  => { "acme_cli.gemspec" => gemspec("acme_cli", depends_on: "acme") },
      "acme_site" => { "Gemfile" => "source 'https://rubygems.org'\n" }
    }.to_h { |name, files| [name, { ".loki" => fetch_loki.call(name) }.merge(files)] }

    build_workspace(root, repos.merge(components))
    FileUtils.mkdir_p(File.join(root, "notes"))
    File.write(File.join(root, ".loki"), workspace_project_loki(apps ? project_component_lists(apps) : ""))
    root
  end
end

# Loads the workspace files into this process once, from an empty directory
# so their @@repos-style lists start empty. Tests set the class variables
# they need (and restore them) rather than relying on load-time discovery.
module LokiInProcess
  @loaded = false

  def self.load_workspace!
    return if @loaded

    Dir.mktmpdir do |empty|
      Dir.chdir(empty) do
        DevFiles.workspace.each do |f|
          $LOADED_FEATURES << f
          load f
        end
      end
    end
    @loaded = true
  end

  def tasks = Tasks.new

  # Sets Tasks class variables for the duration of the block.
  def with_class_vars(vars)
    saved = vars.keys.to_h { [it, Tasks.class_variable_defined?(it) ? Tasks.class_variable_get(it) : :__undefined__] }
    vars.each { |k, v| Tasks.class_variable_set(k, v) }
    yield
  ensure
    saved.each do |k, v|
      v == :__undefined__ ? Tasks.remove_class_variable(k) : Tasks.class_variable_set(k, v)
    end
  end
end
