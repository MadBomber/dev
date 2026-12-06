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
