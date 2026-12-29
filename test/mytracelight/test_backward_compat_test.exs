defmodule MyTraceLight.TestBackwardCompatTest do
  use MyTraceLight.Case, async: true

  alias MyTraceLight.Test, as: MyTraceLightTest

  describe "original behavior without setup_mytracelight" do
    test "capture_exception returns {:ok, \"\"}" do
      assert {:ok, ""} =
               MyTraceLight.capture_exception(%RuntimeError{message: "boom"}, result: :sync)
    end

    test "capture_message returns {:ok, \"\"}" do
      assert {:ok, ""} = MyTraceLight.capture_message("hello", result: :sync)
    end
  end

  describe "original helper workflow" do
    test "start_collecting_mytracelight_reports then pop_mytracelight_reports" do
      assert :ok = MyTraceLightTest.start_collecting_mytracelight_reports()

      assert {:ok, ""} =
               MyTraceLight.capture_exception(%RuntimeError{message: "collected"}, result: :sync)

      assert {:ok, ""} = MyTraceLight.capture_message("also collected", result: :sync)

      events = MyTraceLightTest.pop_mytracelight_reports()
      assert length(events) == 2
      assert Enum.any?(events, &(&1.original_exception == %RuntimeError{message: "collected"}))
      assert Enum.any?(events, &match?(%{message: %{formatted: "also collected"}}, &1))
    end

    test "start_collecting_mytracelight_reports then pop_mytracelight_transactions" do
      assert :ok = MyTraceLightTest.start_collecting_mytracelight_reports()

      transaction =
        MyTraceLight.Transaction.new(%{
          span_id: "compat-span",
          start_timestamp: "2025-01-01T00:00:00Z",
          timestamp: "2025-01-02T00:00:00Z",
          contexts: %{trace: %{trace_id: "compat-trace", span_id: "compat-span"}},
          spans: []
        })

      assert {:ok, ""} = MyTraceLight.send_transaction(transaction, result: :sync)

      assert [%MyTraceLight.Transaction{} = collected] =
               MyTraceLightTest.pop_mytracelight_transactions()

      assert collected.span_id == "compat-span"
    end

    test "events and transactions are kept separate" do
      assert :ok = MyTraceLightTest.start_collecting_mytracelight_reports()

      assert {:ok, ""} = MyTraceLight.capture_message("an event", result: :sync)

      transaction =
        MyTraceLight.Transaction.new(%{
          span_id: "sep-span",
          start_timestamp: "2025-01-01T00:00:00Z",
          timestamp: "2025-01-02T00:00:00Z",
          contexts: %{trace: %{trace_id: "sep-trace", span_id: "sep-span"}},
          spans: []
        })

      assert {:ok, ""} = MyTraceLight.send_transaction(transaction, result: :sync)

      assert [%MyTraceLight.Event{}] = MyTraceLightTest.pop_mytracelight_reports()
      assert [%MyTraceLight.Transaction{}] = MyTraceLightTest.pop_mytracelight_transactions()
    end

    test "pop clears collected items" do
      assert :ok = MyTraceLightTest.start_collecting_mytracelight_reports()

      assert {:ok, ""} = MyTraceLight.capture_message("once", result: :sync)
      assert [_] = MyTraceLightTest.pop_mytracelight_reports()
      assert [] == MyTraceLightTest.pop_mytracelight_reports()
    end
  end

  describe "with dsn: nil" do
    setup do
      assert :ok = MyTraceLightTest.start_collecting_mytracelight_reports()
      MyTraceLight.Test.Config.put(dsn: nil)
      :ok
    end

    test "capture_exception/2 returns :ignored and routes the event to the collector" do
      assert :ignored =
               MyTraceLight.capture_exception(%RuntimeError{message: "boom"}, result: :sync)

      assert [%MyTraceLight.Event{} = event] = MyTraceLightTest.pop_mytracelight_reports()
      assert event.original_exception == %RuntimeError{message: "boom"}
    end

    test "capture_message/2 returns :ignored and routes the event to the collector" do
      assert :ignored = MyTraceLight.capture_message("hello world", result: :sync)

      assert [%MyTraceLight.Event{} = event] = MyTraceLightTest.pop_mytracelight_reports()
      assert event.message.formatted == "hello world"
    end

    test "send_transaction/2 returns :ignored and routes the transaction to the collector" do
      transaction =
        MyTraceLight.Transaction.new(%{
          span_id: "nil-dsn-span",
          start_timestamp: "2025-01-01T00:00:00Z",
          timestamp: "2025-01-02T00:00:00Z",
          contexts: %{trace: %{trace_id: "nil-dsn-trace", span_id: "nil-dsn-span"}},
          spans: []
        })

      assert :ignored = MyTraceLight.send_transaction(transaction, result: :sync)

      assert [%MyTraceLight.Transaction{} = collected] =
               MyTraceLightTest.pop_mytracelight_transactions()

      assert collected.span_id == "nil-dsn-span"
    end

    test "capture_check_in/1 returns :ignored without raising" do
      assert :ignored =
               MyTraceLight.capture_check_in(status: :ok, monitor_slug: "nil-dsn-job")
    end

    test "capturing the same event twice does not pollute the dedupe table" do
      MyTraceLight.Test.Config.put(dedup_events: true)

      exception = %RuntimeError{
        message: "dedupe-regression-#{System.unique_integer([:positive])}"
      }

      assert :ignored = MyTraceLight.capture_exception(exception, result: :sync)
      assert :ignored = MyTraceLight.capture_exception(exception, result: :sync)
    end
  end
end
