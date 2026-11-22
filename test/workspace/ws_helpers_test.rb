# frozen_string_literal: true

require_relative "../test_helper"

LokiInProcess.load_workspace!

# The workspace's no_commands helpers, called directly.
class WsHelpersTest < Minitest::Test
  include LokiInProcess
  include WorkspaceFixture
  extend WorkspaceFixture

  def gem_repo(root, name, files)
    build_workspace(root, name => files)
    File.join(root, name)
  end

  # --- version reading (ws_repos#version_rb_file, ws_overview#extract_gem_version,
  #     ws_sync#read_version_file)
  #
  #   plain    lib/plain/version.rb only
  #   bare     no version.rb at all
  #   nested   lib/nested/version.rb plus a deeper lib/nested/api/version.rb,
  #            which sorts first in a lib/**/version.rb glob
  #   renamed  repo name differs from its lib/ dir, so no preferred path
  #
  # Built once; these tests only read it.
  def self.version_repos
    @version_repos ||= build_workspace(
      WorkspaceFixture.suite_tmpdir,
      "plain"   => { "lib/plain/version.rb" => version_rb("Plain", "1.2.3") },
      "bare"    => { "lib/bare.rb" => "" },
      "nested"  => { "lib/nested/version.rb"     => version_rb("Nested", "1.2.3"),
                     "lib/nested/api/version.rb" => version_rb("Nested::Api", "9.9.9") },
      "renamed" => { "lib/other/version.rb" => version_rb("Other", "3.0.0") }
    )
  end

  def version_repo(name) = File.join(self.class.version_repos, name)

  def test_extract_gem_version_reads_version_rb
    repo = version_repo("plain")

    assert_equal "1.2.3", tasks.extract_gem_version(repo)
    assert_equal "1.2.3", tasks.read_version_file(repo)
  end

  def test_missing_version_rb_is_reported_not_raised
    repo = version_repo("bare")

    assert_nil tasks.version_rb_file(repo)
    assert_equal "(version.rb not found)", tasks.extract_gem_version(repo)
    assert_equal "(not found)", tasks.read_version_file(repo)
  end

  # The gem's own lib/<name>/version.rb is the one dev/gem_tasks.loki's
  # gem_version prefers, and these should agree with it.
  def test_gem_version_comes_from_lib_name_version_rb_not_the_first_glob_match
    repo = version_repo("nested")

    assert_equal File.join(repo, "lib/nested/version.rb"), tasks.version_rb_file(repo)
    assert_equal "1.2.3", tasks.extract_gem_version(repo)
    assert_equal "1.2.3", tasks.read_version_file(repo)
  end

  def test_without_a_lib_name_version_rb_the_first_one_found_is_used
    repo = version_repo("renamed")

    assert_equal File.join(repo, "lib/other/version.rb"), tasks.version_rb_file(repo)
    assert_equal "3.0.0", tasks.extract_gem_version(repo)
  end

  # --- version writing (ws_sync#write_version_file); each test gets its own repo

  def test_write_version_file_keeps_the_quote_style
    Dir.mktmpdir do |root|
      repo = gem_repo(root, "acme", "lib/acme/version.rb" => "module Acme\n  VERSION = '1.0.0'\nend\n")

      tasks.write_version_file(repo, "2.0.0")

      assert_equal "module Acme\n  VERSION = '2.0.0'\nend\n", File.read(File.join(repo, "lib/acme/version.rb"))
      assert_equal "2.0.0", tasks.read_version_file(repo)
    end
  end

  def test_write_version_file_leaves_a_deeper_version_rb_alone
    Dir.mktmpdir do |root|
      repo = gem_repo(root, "acme",
                      "lib/acme/version.rb"     => version_rb("Acme", "1.0.0"),
                      "lib/acme/api/version.rb" => version_rb("Acme::Api", "9.9.9"))

      tasks.write_version_file(repo, "2.0.0")

      assert_equal version_rb("Acme", "2.0.0"), File.read(File.join(repo, "lib/acme/version.rb"))
      assert_equal version_rb("Acme::Api", "9.9.9"), File.read(File.join(repo, "lib/acme/api/version.rb"))
    end
  end

  # --- bundle mode (ws_sync)

  def test_bundle_mode_defaults_to_dev_without_a_mode_file
    Dir.mktmpdir do |root|
      Dir.chdir(root) { assert_equal "dev", tasks.current_bundle_mode }
    end
  end

  def test_set_bundle_mode_writes_the_mode_file_and_names_envrc_overrides
    Dir.mktmpdir do |root|
      build_workspace(root,
                      "clean"    => { ".envrc" => "source_up\n" },
                      "override" => { ".envrc" => "export BUNDLE_GEMFILE=Gemfile\n" })

      out, = Dir.chdir(root) do
        with_class_vars(:@@repos => %w[clean override]) do
          capture_io { tasks.set_bundle_mode("prod", "Gemfile") }
        end
      end

      assert_equal "prod\n", File.read(File.join(root, ".bundle_mode"))
      assert_match(/^\s+override$/, out)
      refute_match(/^\s+clean$/, out)
    end
  end

  # --- component lists (ws_repos#workspace_apps, #workspace_libs)

  def test_component_lists_default_to_no_apps_and_every_gem_a_library
    with_class_vars(:@@gems => %w[acme acme-foo acme_cli]) do
      assert_empty tasks.workspace_apps
      assert_equal %w[acme acme-foo acme_cli], tasks.workspace_libs
    end
  end

  def test_project_apps_come_out_of_the_default_libraries
    with_class_vars(:@@gems => %w[acme acme-foo acme_cli], :@@apps => %w[acme_cli]) do
      assert_equal %w[acme_cli], tasks.workspace_apps
      assert_equal %w[acme acme-foo], tasks.workspace_libs
    end
  end

  def test_project_libs_win_over_the_default
    with_class_vars(:@@gems => %w[acme acme-foo], :@@libs => %w[acme]) do
      assert_equal %w[acme], tasks.workspace_libs
    end
  end

  # --- ws_quality table badges

  def test_gate_badge
    assert_includes tasks.gate_badge(true), "PASS"
    assert_includes tasks.gate_badge(false), "FAIL"
  end
end
