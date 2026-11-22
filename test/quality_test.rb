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
