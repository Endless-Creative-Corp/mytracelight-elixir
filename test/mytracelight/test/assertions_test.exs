defmodule MyTraceLight.Test.AssertionsTest do
  use ExUnit.Case, async: true

  import MyTraceLight.Test.Assertions

  alias MyTraceLight.Test, as: MyTraceLightTest

  # All tests use direct ETS insertion to isolate assertion logic from the
  # event collection pipeline. This avoids stray events from background
  # processes (TelemetryProcessor scheduler) that can bleed in during
  # full suite runs.

  describe "assert_mytracelight_report/2 auto-pop with :event" do
    setup do
      MyTraceLightTest.setup_mytracelight()
    end

    test "pops exactly 1 event and validates criteria" do
      insert_event(level: :error, message: msg("hello"))

      event =
        assert_mytracelight_report(:event,
          level: :error,
          message: %{formatted: "hello"}
        )

      assert %MyTraceLight.Event{} = event
    end

    test "validates nested map subset matching" do
      insert_event(level: :error, tags: %{env: "test", region: "us"})

      assert_mytracelight_report(:event, tags: %{env: "test"})
    end

    test "validates regex matching" do
      insert_event(level: :error, message: msg("hello world"))

      assert_mytracelight_report(:event, message: %{formatted: ~r/hello/})
    end

    test "returns the matched item for further assertions" do
      insert_event(
        level: :error,
        original_exception: %RuntimeError{message: "boom"}
      )

      event = assert_mytracelight_report(:event, level: :error)
      assert event.original_exception == %RuntimeError{message: "boom"}
    end

    test "fails when 0 items captured" do
      assert_raise ExUnit.AssertionError,
                   ~r/Expected 1 MyTraceLight event within 10ms, got 0/,
                   fn ->
                     assert_mytracelight_report(:event, level: :error, timeout: 10)
                   end
    end

    test "fails when 2+ items captured" do
      insert_event(level: :error, message: msg("first"))
      insert_event(level: :error, message: msg("second"))

      assert_raise ExUnit.AssertionError, ~r/Expected exactly 1 MyTraceLight event, got 2/, fn ->
        assert_mytracelight_report(:event, level: :error)
      end
    end

    test "fails on field mismatch with clear error" do
      insert_event(level: :error)

      error =
        assert_raise ExUnit.AssertionError, fn ->
          assert_mytracelight_report(:event, level: :warning)
        end

      assert error.message =~ "MyTraceLight event assertion failed"
      assert error.message =~ ":level"
      assert error.message =~ "expected:"
      assert error.message =~ ":warning"
    end
  end

  describe "assert_mytracelight_report/2 auto-pop with :transaction" do
    setup do
      MyTraceLightTest.setup_mytracelight()
    end

    test "pops exactly 1 transaction and validates criteria" do
      insert_transaction(span_id: "parent-312")

      assert_mytracelight_report(:transaction, span_id: "parent-312")
    end
  end

  describe "assert_mytracelight_report/2 auto-pop with :log" do
    setup do
      MyTraceLightTest.setup_mytracelight()
    end

    test "pops exactly 1 log and validates criteria" do
      insert_log_event(:info, "test log message")

      assert_mytracelight_report(:log, body: "test log message", level: :info)
    end
  end

  describe "assert_mytracelight_report/2 with explicit data" do
    test "validates a struct with atom-key criteria" do
      event = build_event(level: :error, message: msg("hello"))

      result = assert_mytracelight_report(event, level: :error, message: %{formatted: "hello"})
      assert result == event
    end

    test "validates a JSON map with string-key criteria" do
      json_map = %{
        "level" => "error",
        "message" => %{"formatted" => "hello"},
        "tags" => %{"env" => "test", "region" => "us"}
      }

      assert_mytracelight_report(json_map, [{"level", "error"}, {"tags", %{"env" => "test"}}])
    end

    test "atom-key criteria works on JSON maps via fallback" do
      json_map = %{"level" => "error", "message" => %{"formatted" => "hello"}}

      assert_mytracelight_report(json_map, level: "error")
    end

    test "unwraps a single-element list" do
      json_map = %{"level" => "error"}

      assert_mytracelight_report([json_map], [{"level", "error"}])
    end

    test "fails on multi-element list" do
      items = [%{"level" => "error"}, %{"level" => "warning"}]

      assert_raise ExUnit.AssertionError, ~r/Expected exactly 1 MyTraceLight report, got 2/, fn ->
        assert_mytracelight_report(items, [{"level", "error"}])
      end
    end

    test "fails on empty list" do
      assert_raise ExUnit.AssertionError, ~r/Expected exactly 1 MyTraceLight report, got 0/, fn ->
        assert_mytracelight_report([], [{"level", "error"}])
      end
    end
  end

  describe "assert_mytracelight_log/2,3" do
    setup do
      MyTraceLightTest.setup_mytracelight()
    end

    test "finds matching log by level and exact body" do
      insert_log_event(:info, "User session started")

      log = assert_mytracelight_log(:info, "User session started")
      assert %MyTraceLight.LogEvent{} = log
      assert log.body == "User session started"
    end

    test "finds matching log by level and regex body" do
      insert_log_event(:info, "User session started for user 42")

      log = assert_mytracelight_log(:info, ~r/session started/)
      assert log.body == "User session started for user 42"
    end

    test "supports extra criteria" do
      insert_log_event(:info, "test message", trace_id: "abc123")

      log = assert_mytracelight_log(:info, "test message", trace_id: "abc123")
      assert log.trace_id == "abc123"
    end

    test "fails when no matching log found" do
      insert_log_event(:info, "other message")

      assert_raise ExUnit.AssertionError, ~r/No matching MyTraceLight log found/, fn ->
        assert_mytracelight_log(:error, "nonexistent message", timeout: 10)
      end
    end

    test "skips logs that don't match level" do
      insert_log_event(:info, "hello")

      assert_raise ExUnit.AssertionError, ~r/No matching MyTraceLight log found/, fn ->
        assert_mytracelight_log(:error, "hello", timeout: 10)
      end
    end
  end

  describe "find_mytracelight_report!/2" do
    setup do
      MyTraceLightTest.setup_mytracelight()
    end

    test "finds first matching item in a list of structs" do
      insert_event(level: :error, message: msg("first"))
      insert_event(level: :error, message: msg("second"))

      events = MyTraceLightTest.pop_mytracelight_reports()
      event = find_mytracelight_report!(events, message: %{formatted: "second"})

      assert event.message.formatted == "second"
    end

    test "finds with regex matching" do
      insert_event(level: :error, message: msg("hello world"))
      insert_event(level: :error, message: msg("goodbye world"))

      events = MyTraceLightTest.pop_mytracelight_reports()
      event = find_mytracelight_report!(events, message: %{formatted: ~r/goodbye/})

      assert event.message.formatted == "goodbye world"
    end

    test "works with JSON maps and string keys" do
      items = [
        %{"level" => "error", "message" => %{"formatted" => "first"}},
        %{"level" => "warning", "message" => %{"formatted" => "second"}}
      ]

      item = find_mytracelight_report!(items, [{"level", "warning"}])
      assert item["message"]["formatted"] == "second"
    end

    test "atom keys work on JSON maps via fallback" do
      items = [
        %{"level" => "error"},
        %{"level" => "warning"}
      ]

      item = find_mytracelight_report!(items, level: "warning")
      assert item["level"] == "warning"
    end

    test "fails with descriptive error when no match" do
      insert_event(level: :error, message: msg("hello"))

      events = MyTraceLightTest.pop_mytracelight_reports()

      error =
        assert_raise ExUnit.AssertionError, fn ->
          find_mytracelight_report!(events, message: %{formatted: "nonexistent"})
        end

      assert error.message =~ "No matching MyTraceLight report found"
      assert error.message =~ "1 item(s)"
    end

    test "fails on empty list" do
      assert_raise ExUnit.AssertionError,
                   ~r/No matching MyTraceLight report found in 0 item/,
                   fn ->
                     find_mytracelight_report!([], level: :error)
                   end
    end
  end

  describe "assert_mytracelight_report/2 auto-pop with :metric" do
    setup do
      MyTraceLightTest.setup_mytracelight()
    end

    test "pops exactly 1 metric and validates criteria" do
      insert_metric(type: :counter, name: "button.clicks", value: 1)

      assert_mytracelight_report(:metric, type: :counter, name: "button.clicks", value: 1)
    end

    test "validates nested map subset matching" do
      insert_metric(type: :gauge, name: "memory.usage", value: 512, attributes: %{pool: "main"})

      assert_mytracelight_report(:metric, attributes: %{pool: "main"})
    end

    test "returns the matched item for further assertions" do
      insert_metric(type: :distribution, name: "response.time", value: 42.5, unit: "millisecond")

      metric = assert_mytracelight_report(:metric, name: "response.time")
      assert metric.type == :distribution
      assert metric.unit == "millisecond"
    end

    test "fails when 0 metrics captured" do
      assert_raise ExUnit.AssertionError,
                   ~r/Expected 1 MyTraceLight metric within 10ms, got 0/,
                   fn ->
                     assert_mytracelight_report(:metric, name: "button.clicks", timeout: 10)
                   end
    end

    test "fails on field mismatch with clear error" do
      insert_metric(type: :counter, name: "button.clicks", value: 1)

      error =
        assert_raise ExUnit.AssertionError, fn ->
          assert_mytracelight_report(:metric, type: :gauge)
        end

      assert error.message =~ "MyTraceLight metric assertion failed"
      assert error.message =~ ":type"
    end
  end

  describe "await behaviour" do
    setup do
      MyTraceLightTest.setup_mytracelight()
    end

    test "polling catches an item inserted mid-wait" do
      table = Process.get(:mytracelight_test_collector)

      Task.start(fn ->
        Process.sleep(30)
        event = build_event(level: :error)
        :ets.insert(table, {System.unique_integer([:monotonic]), event})
      end)

      assert_mytracelight_report(:event, level: :error, timeout: 500)
    end

    test ":timeout option is respected when item never arrives" do
      before = System.monotonic_time(:millisecond)

      assert_raise ExUnit.AssertionError, ~r/within 50ms/, fn ->
        assert_mytracelight_report(:event, level: :error, timeout: 50)
      end

      elapsed = System.monotonic_time(:millisecond) - before
      assert elapsed < 500, "expected fast failure, waited #{elapsed}ms"
    end

    test "assert_mytracelight_log awaits for a matching log even when non-matching logs arrive first" do
      table = Process.get(:mytracelight_test_collector)
      now = System.system_time(:microsecond) / 1_000_000

      Task.start(fn ->
        Process.sleep(10)
        noise = struct!(MyTraceLight.LogEvent, level: :info, body: "unrelated", timestamp: now)
        :ets.insert(table, {System.unique_integer([:monotonic]), noise})

        Process.sleep(30)
        target = struct!(MyTraceLight.LogEvent, level: :info, body: "target log", timestamp: now)
        :ets.insert(table, {System.unique_integer([:monotonic]), target})
      end)

      log = assert_mytracelight_log(:info, "target log", timeout: 500)
      assert log.body == "target log"
    end

    test "maybe_flush is a no-op when no processor is registered in pdict" do
      Process.delete(:mytracelight_telemetry_processor)
      refute Process.get(:mytracelight_telemetry_processor)

      insert_event(level: :error)
      assert_mytracelight_report(:event, level: :error)
    end
  end

  describe "integration with real event pipeline" do
    setup do
      MyTraceLightTest.setup_mytracelight()
    end

    test "assert_mytracelight_report works with captured events" do
      MyTraceLight.capture_message("integration test", result: :sync)

      events = MyTraceLightTest.pop_mytracelight_reports()
      event = find_mytracelight_report!(events, message: %{formatted: "integration test"})
      assert event.level == :error
    end

    test "assert_mytracelight_report works with captured transactions" do
      tx =
        MyTraceLight.Transaction.new(%{
          span_id: "int-test-span",
          start_timestamp: "2025-01-01T00:00:00Z",
          timestamp: "2025-01-02T02:03:00Z",
          contexts: %{trace: %{trace_id: "trace-int", span_id: "int-test-span"}},
          spans: []
        })

      MyTraceLight.send_transaction(tx, result: :sync)

      txs = MyTraceLightTest.pop_mytracelight_transactions()
      found = find_mytracelight_report!(txs, span_id: "int-test-span")
      assert %MyTraceLight.Transaction{} = found
    end
  end

  describe "refute_mytracelight_check_in/2 (message-level)" do
    test "returns :ok when no envelope is received for the ref" do
      assert :ok = refute_mytracelight_check_in(make_ref(), 10)
    end

    test "ignores envelopes addressed to a different ref" do
      send(self(), {:bypass_envelope, make_ref(), "unrelated"})

      assert :ok = refute_mytracelight_check_in(make_ref(), 10)
    end

    test "flunks when an envelope is received for the ref" do
      ref = make_ref()
      send(self(), {:bypass_envelope, ref, ~s({"type":"check_in"})})

      assert_raise ExUnit.AssertionError, ~r/expected no check-in/, fn ->
        refute_mytracelight_check_in(ref, 10)
      end
    end
  end

  describe "refute_mytracelight_check_in/2 with real pipeline" do
    setup do
      MyTraceLightTest.setup_mytracelight(collect_envelopes: [type: "check_in"])
    end

    test "returns :ok when no check-in was captured", %{ref: ref} do
      assert :ok = refute_mytracelight_check_in(ref, 50)
    end

    test "flunks (after flushing the pipeline) when a check-in was captured", %{ref: ref} do
      {:ok, _id} = MyTraceLight.capture_check_in(status: :ok, monitor_slug: "refute-test")

      assert_raise ExUnit.AssertionError, ~r/expected no check-in/, fn ->
        refute_mytracelight_check_in(ref)
      end
    end
  end

  # Test helpers — direct ETS insertion for isolation

  defp msg(text) do
    %MyTraceLight.Interfaces.Message{formatted: text}
  end

  defp build_event(attrs) do
    defaults = %{
      event_id: MyTraceLight.UUID.uuid4_hex(),
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      platform: :elixir
    }

    struct!(MyTraceLight.Event, Map.merge(defaults, Map.new(attrs)))
  end

  defp insert_event(attrs) do
    event = build_event(attrs)
    table = Process.get(:mytracelight_test_collector)
    :ets.insert(table, {System.unique_integer([:monotonic]), event})
    event
  end

  defp insert_transaction(attrs) do
    defaults = %{
      event_id: MyTraceLight.UUID.uuid4_hex(),
      span_id: "default-span",
      start_timestamp: "2025-01-01T00:00:00Z",
      timestamp: "2025-01-02T02:03:00Z",
      contexts: %{trace: %{trace_id: "trace-default", span_id: "default-span"}},
      spans: [],
      platform: "elixir"
    }

    tx = struct!(MyTraceLight.Transaction, Map.merge(defaults, Map.new(attrs)))
    table = Process.get(:mytracelight_test_collector)
    :ets.insert(table, {System.unique_integer([:monotonic]), tx})
    tx
  end

  defp insert_log_event(level, body, extra \\ []) do
    log_event =
      struct!(
        MyTraceLight.LogEvent,
        Keyword.merge(
          [level: level, body: body, timestamp: System.system_time(:microsecond) / 1_000_000],
          extra
        )
      )

    table = Process.get(:mytracelight_test_collector)
    :ets.insert(table, {System.unique_integer([:monotonic]), log_event})
    log_event
  end

  defp insert_metric(attrs) do
    defaults = [
      type: :counter,
      name: "test.metric",
      value: 1,
      timestamp: System.system_time(:nanosecond) / 1_000_000_000
    ]

    metric = struct!(MyTraceLight.Metric, Keyword.merge(defaults, attrs))
    table = Process.get(:mytracelight_test_collector)
    :ets.insert(table, {System.unique_integer([:monotonic]), metric})
    metric
  end

  describe "assert_mytracelight_metric/2" do
    setup do
      MyTraceLightTest.setup_mytracelight()
    end

    test "finds metric by type when multiple metrics exist" do
      insert_metric(type: :counter, name: "clicks", value: 5)
      insert_metric(type: :distribution, name: "response.time", value: 42.5)

      metric = assert_mytracelight_metric(:counter, name: "clicks")
      assert %MyTraceLight.Metric{} = metric
      assert metric.type == :counter
      assert metric.name == "clicks"
      assert metric.value == 5
    end

    test "uses find semantics - succeeds when target is among many" do
      insert_metric(type: :counter, name: "sync.read.entities", value: 1)
      insert_metric(type: :distribution, name: "sync.read.entities.count", value: 10)

      metric = assert_mytracelight_metric(:distribution, name: "sync.read.entities.count")
      assert metric.value == 10
    end

    test "returns unmatched metrics to inbox for subsequent assertions" do
      insert_metric(type: :counter, name: "first.metric", value: 1)
      insert_metric(type: :distribution, name: "second.metric", value: 99.9)

      assert_mytracelight_metric(:counter, name: "first.metric")
      # Second assertion must still find the distribution metric
      assert_mytracelight_metric(:distribution, name: "second.metric")
    end

    test "matches additional criteria beyond type" do
      insert_metric(
        type: :counter,
        name: "button.clicks",
        value: 1,
        attributes: %{button_id: "submit"}
      )

      insert_metric(
        type: :counter,
        name: "button.clicks",
        value: 1,
        attributes: %{button_id: "cancel"}
      )

      metric =
        assert_mytracelight_metric(:counter,
          name: "button.clicks",
          attributes: %{button_id: "submit"}
        )

      assert metric.attributes[:button_id] == "submit"
    end

    test "fails when no matching metric found" do
      insert_metric(type: :counter, name: "other.metric")

      assert_raise ExUnit.AssertionError, ~r/No matching MyTraceLight metric found/, fn ->
        assert_mytracelight_metric(:gauge, name: "nonexistent", timeout: 10)
      end
    end

    test "fails when type doesn't match" do
      insert_metric(type: :counter, name: "my.metric")

      assert_raise ExUnit.AssertionError, ~r/No matching MyTraceLight metric found/, fn ->
        assert_mytracelight_metric(:gauge, name: "my.metric", timeout: 10)
      end
    end

    test "respects :timeout option" do
      before = System.monotonic_time(:millisecond)

      assert_raise ExUnit.AssertionError, ~r/No matching MyTraceLight metric found/, fn ->
        assert_mytracelight_metric(:counter, name: "missing", timeout: 50)
      end

      elapsed = System.monotonic_time(:millisecond) - before
      assert elapsed < 500, "expected fast failure, waited #{elapsed}ms"
    end

    test "awaits async metrics" do
      table = Process.get(:mytracelight_test_collector)

      Task.start(fn ->
        Process.sleep(30)

        metric =
          struct!(MyTraceLight.Metric,
            type: :counter,
            name: "async.metric",
            value: 1,
            timestamp: System.system_time(:nanosecond) / 1_000_000_000
          )

        :ets.insert(table, {System.unique_integer([:monotonic]), metric})
      end)

      metric = assert_mytracelight_metric(:counter, name: "async.metric", timeout: 500)
      assert metric.name == "async.metric"
    end
  end
end
