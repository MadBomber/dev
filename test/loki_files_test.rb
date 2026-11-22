# frozen_string_literal: true

require_relative "test_helper"

# Every task file must parse, and must load on its own, the way a repo that
# imports just that one file would load it.
class LokiFilesTest < Minitest::Test
  include LokiProcess

  DevFiles.all.each do |path|
    rel = DevFiles.relative(path)

    define_method("test_#{rel.tr('/.', '__')}_parses") do
      result = Prism.parse_file(path)
      assert result.success?, "#{rel} has syntax errors:\n#{result.errors.map(&:message).join("\n")}"
    end
  end

  (DevFiles.top_level + DevFiles.rails + DevFiles.client + DevFiles.workspace).each do |path|
    rel = DevFiles.relative(path)

    define_method("test_#{rel.tr('/.', '__')}_loads_standalone") do
      defs = loki_definitions([path])

      # loki_definitions raises when the load fails; a file that loads but
      # adds nothing has lost its content or its `class Tasks` wrapper.
      defined = defs["commands"] + defs["methods"] + defs["class_vars"].keys
      refute_empty defined, "#{rel} loads on its own but defines no tasks, helpers or class variables"
    end
  end

  def test_dev_dot_loki_loads_every_top_level_file
    defs = loki_definitions([File.join(DEV_ROOT, ".loki")])
    expected = DevFiles.top_level.flat_map { loki_definitions([it])["commands"] }.uniq

    refute_empty expected, "found no top-level tasks to compare against"
    assert_empty expected - defs["commands"], "dev/.loki should define every top-level task"
  end

  def test_dev_dot_loki_does_not_reach_into_subdirectories
    defs = loki_definitions([File.join(DEV_ROOT, ".loki")])

    %w[db dev ticket clone quality_all].each do |task|
      refute_includes defs["commands"], task, "dev/.loki must not pull in rails/, client/ or workspace/"
    end
  end

  def test_workspace_dot_loki_loads_every_workspace_file
    defs = loki_definitions([File.join(WORKSPACE_ROOT, ".loki")])
    expected = loki_definitions(DevFiles.workspace)["commands"]

    refute_empty expected, "found no workspace tasks to compare against"
    assert_equal expected.sort, defs["commands"].sort
  end
end
