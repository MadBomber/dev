# frozen_string_literal: true

require_relative "../test_helper"

# ws_repos derives every repo list from the directory it loads in.
class WsReposTest < Minitest::Test
  include LokiProcess
  include WorkspaceFixture
  extend LokiProcess
  extend WorkspaceFixture

  #   acme       core gem
  #   acme-foo   extension: named acme-*, depends on acme
  #   acme-bar   named acme-*, but no dependency on acme
  #   acme_site  repo with a Gemfile, no gemspec
  #   notes/     plain directory, not a git repo
  #
  # Built and loaded once; every test here only reads the result.
  def self.family_vars
    @family_vars ||= begin
      root = WorkspaceFixture.suite_tmpdir
      build_workspace(root,
                      "acme"      => { "acme.gemspec" => gemspec("acme") },
                      "acme-foo"  => { "acme-foo.gemspec" => gemspec("acme-foo", depends_on: "acme") },
                      "acme-bar"  => { "acme-bar.gemspec" => gemspec("acme-bar") },
                      "acme_site" => { "Gemfile" => "source 'https://rubygems.org'\n" })
      FileUtils.mkdir_p(File.join(root, "notes"))
      loki_definitions([File.join(WORKSPACE_ROOT, "ws_repos.loki")], dir: root)["class_vars"]
    end
  end

  def vars = self.class.family_vars

  def test_repos_are_the_git_subdirectories
    assert_equal %w[acme acme-bar acme-foo acme_site], vars["@@repos"]
    refute_includes vars["@@repos"], "notes", "a directory without .git is not a repo"
  end

  def test_gems_are_the_repos_with_a_gemspec
    assert_equal %w[acme acme-bar acme-foo], vars["@@gems"]
    refute_includes vars["@@gems"], "acme_site", "a Gemfile alone does not make a gem"
  end

  def test_core_is_the_shortest_family_prefix
    assert_equal "acme", vars["@@core"]
  end

  def test_extensions_need_the_name_and_a_core_dependency
    assert_equal %w[acme-foo], vars["@@extensions"]
    refute_includes vars["@@extensions"], "acme-bar", "named acme-* but does not depend on acme"
  end

  def test_family_is_the_core_plus_its_extensions
    assert_equal %w[acme acme-foo], vars["@@family"]
  end

  def test_no_family_means_no_core_and_no_extensions
    Dir.mktmpdir do |root|
      build_workspace(root, "solo" => { "solo.gemspec" => gemspec("solo") })
      vars = loki_definitions([File.join(WORKSPACE_ROOT, "ws_repos.loki")], dir: root)["class_vars"]

      assert_equal %w[solo], vars["@@gems"]
      assert_nil vars["@@core"]
      assert_empty vars["@@extensions"]
      assert_empty vars["@@family"]
    end
  end
end
