defmodule MyTraceLight.TestAutoProcessorTest do
  # This module intentionally does NOT `use MyTraceLight.Case` — it simulates a user of
  # the SDK who only has access to the public `MyTraceLight.Test` helpers and verifies
  # that `setup_mytracelight/1` is sufficient to exercise the TelemetryProcessor
  # pipeline (logs, metrics, send_result: :none).
  use ExUnit.Case, async: false

  import MyTraceLight.Test.Assertions

  alias MyTraceLight.Test, as: MyTraceLightTest

  require Logger

  describe "setup_mytracelight/0 auto-starts a per-test TelemetryProcessor" do
    test "returns :telemetry_processor in the context map" do
      ctx = MyTraceLightTest.setup_mytracelight()

      assert is_map(ctx)
      assert Map.has_key?(ctx, :bypass)
      assert Map.has_key?(ctx, :telemetry_processor)

      processor_name = ctx.telemetry_processor
      assert is_atom(processor_name)
      assert Atom.to_string(processor_name) =~ ~r/^test_telemetry_processor_\d+$/
    end

    test "registers the processor in the process dictionary" do
      %{telemetry_processor: processor_name} = MyTraceLightTest.setup_mytracelight()

      assert Process.get(:mytracelight_telemetry_processor) == processor_name
    end

    test "the scheduler is allowed in this test's config scope" do
      %{telemetry_processor: processor_name} = MyTraceLightTest.setup_mytracelight()

      scheduler_pid = MyTraceLight.TelemetryProcessor.get_scheduler(processor_name)
      assert is_pid(scheduler_pid)
      assert Process.alive?(scheduler_pid)
    end

    test "is idempotent — calling twice reuses the same processor" do
      %{telemetry_processor: first} = MyTraceLightTest.setup_mytracelight()
      second = MyTraceLightTest.setup_telemetry_processor()

      assert first == second
    end
  end

  describe "log events flow through the auto-started TelemetryProcessor" do
    @describetag :capture_log

    setup do
      ctx = MyTraceLightTest.setup_mytracelight(logs: [level: :info])

      handler_name = :"mytracelight_auto_processor_logs_#{System.unique_integer([:positive])}"

      handler_config = %{config: %{}}

      :ok = :logger.add_handler(handler_name, MyTraceLight.LoggerHandler, handler_config)

      on_exit(fn ->
        _ = :logger.remove_handler(handler_name)
      end)

      ctx
    end

    test "a log emitted via Logger is captured via the pipeline" do
      Logger.info("auto processor regression")

      assert_mytracelight_log(:info, "auto processor regression")
    end
  end
end
