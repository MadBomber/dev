# frozen_string_literal: true

require_relative "test_helper"

quality = File.join(DEV_ROOT, "quality.loki")
unless $LOADED_FEATURES.include?(quality)
  $LOADED_FEATURES << quality
  load quality
end

# The commands quality.loki's test, test_verbose and test_check run.
class QualityTestCommandTest < Minitest::Test
  def tasks = Tasks.new

  def test_minitest_runs_through_its_own_runner_never_rake
    assert_equal "bundle exec minitest", tasks.minitest_command
    assert_equal "bundle exec minitest --verbose", tasks.minitest_command(verbose: true)
  end

  def test_minitest_passes_arguments_through_shell_escaped
    assert_equal "bundle exec minitest test/a\\ b_test.rb -n /foo\\|bar/",
                 tasks.minitest_command(["test/a b_test.rb", "-n", "/foo|bar/"])
    assert_equal "bundle exec minitest --verbose -n /x/", tasks.minitest_command(["-n", "/x/"], verbose: true)
  end

  def test_a_rakefile_does_not_bring_rake_back
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        File.write("Rakefile", "")

        assert_equal "bundle exec minitest", tasks.test_command(runner: :minitest)
        assert_equal "bundle exec minitest --verbose", tasks.test_command(runner: :minitest, verbose: true)
      end
    end
  end

  def test_test_command_follows_the_runner
    assert_equal "bundle exec minitest -n /x/", tasks.test_command(["-n", "/x/"], runner: :minitest)
    assert_equal "bundle exec rspec spec/a_spec.rb", tasks.test_command(["spec/a_spec.rb"], runner: :rspec)
    assert_equal "bundle exec rspec --format documentation", tasks.test_command(runner: :rspec, verbose: true)
  end
end

# jscpd_check: which jscpd it runs and the one-line summary it reports.
class QualityJscpdTest < Minitest::Test
  def tasks = Tasks.new

  # The tail of jscpd's console report: the totals row, the clone count and,
  # over the threshold, the error line.
  REPORT = <<~TEXT
    │ Total:     │ 804            │ 75646       │ 570727       │ 15           │ 276 (0.36%)      │ 2341 (0.41%)      │
    └────────────┴────────────────┴─────────────┴──────────────┴──────────────┴──────────────────┴───────────────────┘
    Found 15 clones.
  TEXT

  def test_summary_reads_the_clone_count_and_duplicated_lines
    assert_equal "15 clones, 0.36% duplicated", tasks.jscpd_summary(REPORT)
  end

  def test_summary_names_the_threshold_it_passed
    over = "#{REPORT}ERROR: jscpd found too many duplicates (7.17%) over threshold (2%)\n"

    assert_equal "15 clones, 0.36% duplicated, over the 2% threshold", tasks.jscpd_summary(over)
  end

  def test_summary_says_clone_for_one
    assert_equal "1 clone", tasks.jscpd_summary("Found 1 clone.\n")
  end

  def test_summary_is_nil_without_a_clone_count
    assert_nil tasks.jscpd_summary("npm error could not determine executable to run\n")
  end

  def test_command_prefers_jscpd_then_npx_then_nothing
    with_path("jscpd", "npx") { assert_equal "jscpd", tasks.jscpd_command }
    with_path("npx") { assert_equal "npx -y jscpd@4", tasks.jscpd_command }
    with_path { assert_nil tasks.jscpd_command }
  end

  private

  # Runs the block with PATH holding only a directory of empty executables
  # named +commands+.
  def with_path(*commands)
    Dir.mktmpdir do |dir|
      commands.each do |command|
        path = File.join(dir, command)
        FileUtils.touch(path)
        File.chmod(0o755, path)
      end
      original = ENV.fetch("PATH", nil)
      ENV["PATH"] = dir
      yield
    ensure
      ENV["PATH"] = original
    end
  end
end

# The lockfile the Bundler Audit gate hands to bundle-audit.
class QualityBundleLockfileTest < Minitest::Test
  def tasks = Tasks.new

  def test_a_relative_gemfile_keeps_its_name
    assert_equal "Gemfile.lock", tasks.bundle_lockfile("Gemfile", "/work/app")
    assert_equal "Gemfile.local.lock", tasks.bundle_lockfile("Gemfile.local", "/work/app")
  end

  def test_an_absolute_gemfile_in_the_project_becomes_relative
    assert_equal "Gemfile.local.lock", tasks.bundle_lockfile("/work/app/Gemfile.local", "/work/app")
    assert_equal "gemfiles/rails8.gemfile.lock", tasks.bundle_lockfile("/work/app/gemfiles/rails8.gemfile", "/work/app")
  end

  def test_a_gemfile_outside_the_project_stays_absolute
    assert_equal "/work/application/Gemfile.lock", tasks.bundle_lockfile("/work/application/Gemfile", "/work/app")
  end

  def test_the_default_follows_bundle_gemfile_and_the_working_directory
    original = ENV.fetch("BUNDLE_GEMFILE", nil)
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        ENV["BUNDLE_GEMFILE"] = File.join(Dir.pwd, "Gemfile.local")

        assert_equal "Gemfile.local.lock", tasks.bundle_lockfile
      end
    end
  ensure
    ENV["BUNDLE_GEMFILE"] = original
  end
end

# What a quality run says it checked.
class QualityCheckoutTest < Minitest::Test
  def tasks = Tasks.new

  def git(dir, *args)
    system("git", "-C", dir, *args, out: File::NULL, err: File::NULL) || flunk("git #{args.join(' ')} failed")
  end

  def repository(parent, name)
    dir = File.join(parent, name)
    Dir.mkdir(dir)
    git(dir, "init", "-q", "-b", "trunk")
    File.write(File.join(dir, "a.txt"), "a")
    git(dir, "add", "a.txt")
    identity = %w[-c user.name=t -c user.email=t@example.com -c commit.gpgsign=false]
    git(dir, *identity, "commit", "-q", "-m", "one")
    dir
  end

  def test_path_remotes_are_the_sibling_directories_of_a_lockfile
    lock = <<~LOCK
      PATH
        remote: ../htm-cli
        specs:
          htm-cli (0.2.0)

      PATH
        remote: .
        specs:
          htm (0.2.0)

      GEM
        remote: https://rubygems.org/
    LOCK

    assert_equal ["../htm-cli"], tasks.lockfile_path_remotes(lock)
  end

  def test_a_lockfile_without_path_sections_has_no_remotes
    assert_empty tasks.lockfile_path_remotes("GEM\n  remote: https://rubygems.org/\n  specs:\n")
  end

  def test_identity_names_the_branch_the_commit_and_a_clean_tree
    Dir.mktmpdir do |parent|
      identity = tasks.checkout_identity(repository(parent, "widget"))

      assert_equal "widget", identity[:name]
      assert_equal "trunk", identity[:branch]
      assert_match(/\A\h{7,}\z/, identity[:commit])
      refute identity[:dirty]
    end
  end

  def test_identity_sees_an_uncommitted_file
    Dir.mktmpdir do |parent|
      dir = repository(parent, "widget")
      File.write(File.join(dir, "new.txt"), "x")

      assert tasks.checkout_identity(dir)[:dirty]
    end
  end

  def test_identity_outside_a_checkout_is_only_the_name
    Dir.mktmpdir do |parent|
      dir = File.join(parent, "plain")
      Dir.mkdir(dir)

      assert_equal({ name: "plain" }, tasks.checkout_identity(dir).slice(:name, :commit))
    end
  end

  def test_line_reads_as_repository_branch_commit_and_state
    identity = { name: "htm-cli", branch: "main", commit: "e383bf8", dirty: true }

    assert_equal "Checked: htm-cli  main @ e383bf8, uncommitted changes", tasks.checkout_line("Checked", identity)
    assert_equal "Against: htm-cli  main @ e383bf8, clean (bundled from ../htm-cli)",
                 tasks.checkout_line("Against", identity.merge(dirty: false), note: "bundled from ../htm-cli")
  end

  def test_line_for_a_directory_that_is_not_a_checkout
    assert_equal "Checked: plain  not a git checkout", tasks.checkout_line("Checked", { name: "plain" })
  end

  def test_lines_name_the_checkout_and_each_sibling_the_bundle_uses
    Dir.mktmpdir do |parent|
      here = repository(parent, "cli")
      repository(parent, "core")
      lock = "PATH\n  remote: ../core\n  specs:\n    core (1.0)\n\nPATH\n  remote: .\n  specs:\n    cli (1.0)\n"
      File.write(File.join(here, "Gemfile.local.lock"), lock)

      lines = tasks.quality_checkout_lines(here, "Gemfile.local.lock")

      assert_equal 2, lines.size
      assert_match(/\AChecked: cli  trunk @ \h+, uncommitted changes\z/, lines[0])
      assert_match(%r{\AAgainst: core  trunk @ \h+, clean \(bundled from \.\./core\)\z}, lines[1])
    end
  end

  def test_lines_without_a_lockfile_name_only_the_checkout
    Dir.mktmpdir do |parent|
      lines = tasks.quality_checkout_lines(repository(parent, "solo"), "Gemfile.lock")

      assert_equal 1, lines.size
    end
  end
end
