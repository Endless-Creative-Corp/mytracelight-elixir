defmodule MyTraceLight.TestTest do
  use MyTraceLight.Case, async: false

  require Logger

  import ExUnit.CaptureLog
  import MyTraceLight.Test.Assertions

  alias MyTraceLight.Test, as: MyTraceLightTest

  describe "setup_mytracelight/1" do
    test "opens Bypass and configures DSN" do
      %{bypass: bypass} = MyTraceLightTest.setup_mytracelight()

      dsn = MyTraceLight.Config.dsn()
      assert dsn.endpoint_uri =~ "localhost:#{bypass.port}"
    end

    test "accepts extra config options" do
      MyTraceLightTest.setup_mytracelight(dedup_events: false)

      assert MyTraceLight.Config.dedup_events?() == false
    end

    test "tags the per-test telemetry scheduler for buffered event routing" do
      %{telemetry_processor: processor_name} = MyTraceLightTest.setup_mytracelight()
      scheduler_pid = MyTraceLight.TelemetryProcessor.get_scheduler(processor_name)

      assert MyTraceLight.Test.Registry.lookup_processor_for(scheduler_pid) == processor_name
    end

    test ":telemetry_processor option configures the per-test processor" do
      %{telemetry_processor: name} =
        MyTraceLightTest.setup_mytracelight(
          telemetry_processor: [buffer_configs: %{log: %{batch_size: 1}}]
        )

      log_buffer = MyTraceLight.TelemetryProcessor.get_buffer(name, :log)

      assert :sys.get_state(log_buffer).batch_size == 1
    end

    test ":telemetry_processor option coexists with sibling config options" do
      MyTraceLightTest.setup_mytracelight(
        dedup_events: false,
        telemetry_processor: [buffer_configs: %{log: %{batch_size: 1}}]
      )

      assert MyTraceLight.Config.dedup_events?() == false
    end

    test "re-tags the scheduler after restarting with :telemetry_processor opts" do
      %{telemetry_processor: name} =
        MyTraceLightTest.setup_mytracelight(
          telemetry_processor: [buffer_configs: %{log: %{batch_size: 1}}]
        )

      scheduler_pid = MyTraceLight.TelemetryProcessor.get_scheduler(name)

      assert is_pid(scheduler_pid)
      assert MyTraceLight.Test.Registry.lookup_processor_for(scheduler_pid) == name
    end

    test "does not return a :ref by default" do
      refute Map.has_key?(MyTraceLightTest.setup_mytracelight(), :ref)
    end

    test "collect_envelopes: true returns a ref that captures sent envelopes" do
      %{ref: ref} = MyTraceLightTest.setup_mytracelight(collect_envelopes: true)

      assert {:ok, _} = MyTraceLight.capture_message("collected", result: :sync)

      assert [[{%{"type" => "event"}, event}]] = MyTraceLightTest.collect_envelopes(ref, 1)
      assert event["message"]["formatted"] == "collected"
    end

    test "collect_envelopes accepts collector options forwarded to the collector" do
      %{ref: ref} = MyTraceLightTest.setup_mytracelight(collect_envelopes: [type: "event"])

      assert is_reference(ref)
      assert {:ok, _} = MyTraceLight.capture_message("typed", result: :sync)
      assert [[{%{"type" => "event"}, _}]] = MyTraceLightTest.collect_envelopes(ref, 1)
    end

    test "collector type filter accepts multiple envelope types" do
      %{ref: ref} =
        MyTraceLightTest.setup_mytracelight(collect_envelopes: [type: ["event", "check_in"]])

      assert {:ok, _} = MyTraceLight.capture_message("typed event", result: :sync)

      assert {:ok, _} =
               MyTraceLight.capture_check_in(status: :ok, monitor_slug: "typed-check-in")

      envelopes = MyTraceLightTest.collect_envelopes(ref, 2)

      assert [%{"message" => %{"formatted" => "typed event"}}] =
               MyTraceLightTest.extract_events(envelopes)

      assert [%{"monitor_slug" => "typed-check-in"}] =
               MyTraceLightTest.extract_check_ins(envelopes)
    end

    test "collects envelopes even when the configured response is an HTTP error" do
      test_pid = self()

      %{ref: ref} =
        MyTraceLightTest.setup_mytracelight(
          collect_envelopes: [
            response: fn conn, body ->
              send(test_pid, {:response_body, body})
              Plug.Conn.resp(conn, 503, "unavailable")
            end
          ]
        )

      assert {:error, %MyTraceLight.ClientError{http_response: {503, _, "unavailable"}}} =
               MyTraceLight.capture_message("failed delivery", result: :sync)

      assert_receive {:response_body, body}
      assert body =~ "failed delivery"

      assert_mytracelight_report(MyTraceLightTest.collect_mytracelight_events(ref, 1),
        message: %{formatted: "failed delivery"}
      )
    end

    test "typed collectors skip envelopes that do not contain the requested item" do
      %{ref: ref} = MyTraceLightTest.setup_mytracelight(collect_envelopes: true)

      send(self(), {:bypass_envelope, ref, envelope("log", %{"items" => []})})
      send(self(), {:bypass_envelope, ref, envelope("transaction", %{"transaction" => "first"})})
      send(self(), {:bypass_envelope, ref, envelope("trace_metric", %{"items" => []})})
      send(self(), {:bypass_envelope, ref, envelope("transaction", %{"transaction" => "second"})})

      assert [%{"transaction" => "first"}, %{"transaction" => "second"}] =
               MyTraceLightTest.collect_mytracelight_transactions(ref, 2, timeout: 50)
    end

    test "typed collectors return what arrived when the next envelope times out" do
      %{ref: ref} = MyTraceLightTest.setup_mytracelight(collect_envelopes: true)

      send(self(), {:bypass_envelope, ref, envelope("event", %{"message" => "ignored"})})

      assert [] = MyTraceLightTest.collect_mytracelight_transactions(ref, 1, timeout: 50)
    end

    test "collect_envelopes coexists with :telemetry_processor and config options" do
      %{ref: ref, telemetry_processor: name} =
        MyTraceLightTest.setup_mytracelight(
          dedup_events: false,
          collect_envelopes: true,
          telemetry_processor: [buffer_configs: %{log: %{batch_size: 1}}]
        )

      assert is_reference(ref)
      assert MyTraceLight.Config.dedup_events?() == false

      log_buffer = MyTraceLight.TelemetryProcessor.get_buffer(name, :log)
      assert :sys.get_state(log_buffer).batch_size == 1
    end
  end

  describe "start_collecting_mytracelight_reports/0" do
    test "works as ExUnit setup callback" do
      assert :ok = MyTraceLightTest.start_collecting_mytracelight_reports()
    end

    test "accepts context map for ExUnit setup compatibility" do
      assert :ok = MyTraceLightTest.start_collecting_mytracelight_reports(%{})
    end
  end

  describe "pop_mytracelight_reports/0" do
    setup do
      MyTraceLightTest.setup_mytracelight()
    end

    test "returns events from capture_exception" do
      assert {:ok, _} =
               MyTraceLight.capture_exception(%RuntimeError{message: "boom"}, result: :sync)

      assert [%MyTraceLight.Event{} = event] = MyTraceLightTest.pop_mytracelight_reports()
      assert event.original_exception == %RuntimeError{message: "boom"}
    end

    test "returns events from capture_message" do
      assert {:ok, _} = MyTraceLight.capture_message("hello", result: :sync)

      assert [%MyTraceLight.Event{} = event] = MyTraceLightTest.pop_mytracelight_reports()
      assert event.message.formatted == "hello"
    end

    test "returns full struct data including non-payload fields" do
      assert {:ok, _} =
               MyTraceLight.capture_exception(%RuntimeError{message: "test"},
                 result: :sync,
                 event_source: :plug
               )

      assert [%MyTraceLight.Event{} = event] = MyTraceLightTest.pop_mytracelight_reports()
      assert event.original_exception == %RuntimeError{message: "test"}
      assert event.source == :plug
    end

    test "returns multiple events" do
      assert {:ok, _} = MyTraceLight.capture_message("first", result: :sync)
      assert {:ok, _} = MyTraceLight.capture_message("second", result: :sync)

      events = MyTraceLightTest.pop_mytracelight_reports()
      assert length(events) == 2
      assert [first, second] = events
      assert first.message.formatted == "first"
      assert second.message.formatted == "second"
    end

    test "clears events after pop" do
      assert {:ok, _} = MyTraceLight.capture_message("hello", result: :sync)

      assert [_event] = MyTraceLightTest.pop_mytracelight_reports()
      assert [] == MyTraceLightTest.pop_mytracelight_reports()
    end

    test "returns empty list when no events" do
      assert [] == MyTraceLightTest.pop_mytracelight_reports()
    end

    test "captures events from child processes" do
      test_pid = self()

      {:ok, _child_pid} =
        Task.start_link(fn ->
          assert {:ok, _} = MyTraceLight.capture_message("from child", result: :sync)
          send(test_pid, :done)
        end)

      # Ensure the child is recognized as a caller descendant
      # (Task.start_link propagates $callers)
      assert_receive :done, 5000

      events = MyTraceLightTest.pop_mytracelight_reports()
      assert length(events) == 1
      assert [event] = events
      assert event.message.formatted == "from child"
    end
  end

  describe "pop_mytracelight_transactions/0" do
    setup do
      MyTraceLightTest.setup_mytracelight()
    end

    test "returns transactions" do
      transaction =
        MyTraceLight.Transaction.new(%{
          span_id: "parent-312",
          start_timestamp: "2025-01-01T00:00:00Z",
          timestamp: "2025-01-02T02:03:00Z",
          contexts: %{
            trace: %{
              trace_id: "trace-312",
              span_id: "parent-312"
            }
          },
          spans: []
        })

      assert {:ok, _} = MyTraceLight.send_transaction(transaction, result: :sync)

      assert [%MyTraceLight.Transaction{} = collected] =
               MyTraceLightTest.pop_mytracelight_transactions()

      assert collected.span_id == "parent-312"
    end

    test "does not mix events and transactions" do
      assert {:ok, _} = MyTraceLight.capture_message("event", result: :sync)

      transaction =
        MyTraceLight.Transaction.new(%{
          span_id: "tx-1",
          start_timestamp: "2025-01-01T00:00:00Z",
          timestamp: "2025-01-02T02:03:00Z",
          contexts: %{trace: %{trace_id: "t-1", span_id: "tx-1"}},
          spans: []
        })

      assert {:ok, _} = MyTraceLight.send_transaction(transaction, result: :sync)

      assert [%MyTraceLight.Event{}] = MyTraceLightTest.pop_mytracelight_reports()
      assert [%MyTraceLight.Transaction{}] = MyTraceLightTest.pop_mytracelight_transactions()
    end
  end

  describe "deprecated functions" do
    setup do
      MyTraceLightTest.setup_mytracelight()
    end

    test "start_collecting/1 is a no-op when already collecting" do
      assert :ok = MyTraceLightTest.start_collecting()
    end

    test "cleanup/1 is a no-op" do
      assert :ok = MyTraceLightTest.cleanup(self())
    end
  end

  describe "allow_mytracelight_reports/2 (issue #1052)" do
    setup do
      MyTraceLightTest.setup_mytracelight()
    end

    test "events from a process without $callers are not collected" do
      test_pid = self()

      pid =
        spawn(fn ->
          assert [] == Process.get(:"$callers", [])
          assert {:ok, _} = MyTraceLight.capture_message("from unrelated process", result: :sync)
          send(test_pid, :done)
        end)

      ref = Process.monitor(pid)
      assert_receive :done, 5000
      assert_receive {:DOWN, ^ref, :process, ^pid, _}, 5000

      assert MyTraceLightTest.pop_mytracelight_reports() == []
    end

    test "allow_mytracelight_reports/2 should let an unrelated process report into the test" do
      test_pid = self()

      pid =
        spawn(fn ->
          receive do
            :go ->
              assert {:ok, _} =
                       MyTraceLight.capture_message("from allowed process", result: :sync)

              send(test_pid, :done)
          end
        end)

      ref = Process.monitor(pid)

      assert :ok = MyTraceLightTest.allow_mytracelight_reports(self(), pid)

      send(pid, :go)
      assert_receive :done, 5000
      assert_receive {:DOWN, ^ref, :process, ^pid, _}, 5000

      assert [%MyTraceLight.Event{} = event] = MyTraceLightTest.pop_mytracelight_reports()
      assert event.message.formatted == "from allowed process"
    end

    test "allow_mytracelight_reports/2 is idempotent under the same owner" do
      pid = spawn(fn -> Process.sleep(:infinity) end)
      on_exit(fn -> Process.exit(pid, :kill) end)

      assert :ok = MyTraceLightTest.allow_mytracelight_reports(self(), pid)
      assert :ok = MyTraceLightTest.allow_mytracelight_reports(self(), pid)
    end

    test "allow_mytracelight_reports/2 accepts a zero-arity function returning a pid" do
      pid = spawn(fn -> Process.sleep(:infinity) end)
      on_exit(fn -> Process.exit(pid, :kill) end)

      assert :ok = MyTraceLightTest.allow_mytracelight_reports(self(), fn -> pid end)
    end

    test "allow_mytracelight_reports/2 raises when the function does not return a pid" do
      assert_raise ArgumentError, ~r/expected the function .* to return a pid/, fn ->
        MyTraceLightTest.allow_mytracelight_reports(self(), fn -> :not_a_pid end)
      end
    end
  end

  describe "allow_mytracelight_reports/2 without setup" do
    test "raises a descriptive ArgumentError when owner has not called setup_mytracelight/1" do
      pid = spawn(fn -> Process.sleep(:infinity) end)
      on_exit(fn -> Process.exit(pid, :kill) end)

      assert_raise ArgumentError, ~r/is not collecting MyTraceLight reports/, fn ->
        MyTraceLightTest.allow_mytracelight_reports(self(), pid)
      end
    end
  end

  describe "allow_mytracelight_reports/2 cross-test isolation" do
    setup do
      MyTraceLightTest.setup_mytracelight()
    end

    defp spawn_peer_owner(target, parent) do
      spawn(fn ->
        {:ok, _} =
          NimbleOwnership.get_and_update(
            MyTraceLight.Test.OwnershipServer,
            self(),
            MyTraceLight.Test.Registry.scope_key(),
            fn _ -> {:ok, MyTraceLight.Test.Registry.collector_metadata(:peer_table)} end
          )

        :ok =
          NimbleOwnership.allow(
            MyTraceLight.Test.OwnershipServer,
            self(),
            target,
            :mytracelight_test_scope
          )

        send(parent, {:claimed, self()})

        receive do
          :exit -> :ok
        end
      end)
    end

    test "another live owner cannot steal an allowed pid" do
      target = spawn(fn -> Process.sleep(:infinity) end)
      on_exit(fn -> Process.exit(target, :kill) end)

      peer = spawn_peer_owner(target, self())
      on_exit(fn -> Process.exit(peer, :kill) end)
      assert_receive {:claimed, ^peer}, 5000

      assert_raise ArgumentError, ~r/already allowed by another live test scope/, fn ->
        MyTraceLightTest.allow_mytracelight_reports(self(), target)
      end
    end

    test "after the prior owner exits, the same pid can be re-claimed" do
      target = spawn(fn -> Process.sleep(:infinity) end)
      on_exit(fn -> Process.exit(target, :kill) end)

      peer = spawn_peer_owner(target, self())
      ref = Process.monitor(peer)
      assert_receive {:claimed, ^peer}, 5000

      send(peer, :exit)
      assert_receive {:DOWN, ^ref, :process, ^peer, _}, 5000

      assert :ok = MyTraceLightTest.allow_mytracelight_reports(self(), target)
    end
  end

  describe "before_send wrapping" do
    test "wraps existing before_send callback" do
      test_pid = self()

      MyTraceLightTest.setup_mytracelight(
        before_send: fn event ->
          send(test_pid, {:before_send_called, event.message.formatted})
          event
        end
      )

      assert {:ok, _} = MyTraceLight.capture_message("wrapped", result: :sync)

      # The original callback should have been called
      assert_receive {:before_send_called, "wrapped"}

      # And the event should still be collected
      assert [%MyTraceLight.Event{}] = MyTraceLightTest.pop_mytracelight_reports()
    end

    test "does not collect event when before_send returns nil" do
      MyTraceLightTest.setup_mytracelight(before_send: fn _event -> nil end)

      assert :excluded = MyTraceLight.capture_message("dropped", result: :sync)

      assert [] == MyTraceLightTest.pop_mytracelight_reports()
    end

    test "wraps {module, function} callback" do
      defmodule BeforeSendMFA do
        def callback(event) do
          %{event | fingerprint: ["custom"]}
        end
      end

      MyTraceLightTest.setup_mytracelight(before_send: {BeforeSendMFA, :callback})

      assert {:ok, _} = MyTraceLight.capture_message("mfa test", result: :sync)

      assert [%MyTraceLight.Event{} = event] = MyTraceLightTest.pop_mytracelight_reports()
      assert event.fingerprint == ["custom"]
    end
  end

  describe "pop_mytracelight_logs/0" do
    @describetag :capture_log

    setup do
      ctx = MyTraceLightTest.setup_mytracelight(logs: [level: :info])

      handler_name = :"mytracelight_logs_test_#{System.unique_integer([:positive])}"

      handler_config = %{config: %{}}

      :ok = :logger.add_handler(handler_name, MyTraceLight.LoggerHandler, handler_config)

      on_exit(fn ->
        _ = :logger.remove_handler(handler_name)
      end)

      ctx
    end

    test "collects log events via the TelemetryProcessor pipeline" do
      Logger.info("pop_mytracelight_logs test message")

      assert_mytracelight_log(:info, "pop_mytracelight_logs test message")
    end
  end

  describe "setup_mytracelight/1 routes buffered events from allowed processes" do
    setup do
      MyTraceLightTest.setup_mytracelight()
      :ok
    end

    test "MyTraceLight.Metrics.count/3 from an allowed pid lands in the test's collector" do
      test_pid = self()
      done = make_ref()

      pid =
        spawn(fn ->
          receive do
            :go ->
              MyTraceLight.Metrics.count("allowance.metric.test", 1)
              send(test_pid, done)
          end
        end)

      ref = Process.monitor(pid)

      assert :ok = MyTraceLightTest.allow_mytracelight_reports(self(), pid)

      send(pid, :go)
      assert_receive ^done, 5_000
      assert_receive {:DOWN, ^ref, :process, ^pid, _}, 5_000

      MyTraceLight.TelemetryProcessor.flush()
      MyTraceLight.TelemetryProcessor.flush(MyTraceLight.TelemetryProcessor)

      metrics = MyTraceLightTest.pop_mytracelight_metrics()

      assert Enum.any?(metrics, &(&1.name == "allowance.metric.test")),
             "expected the metric emitted from the allowed pid to land in the " <>
               "test collector, got: #{inspect(metrics)}"
    end
  end

  describe "setup_mytracelight/1 routes buffered logs from allowed processes" do
    @describetag :capture_log

    setup do
      ctx = MyTraceLightTest.setup_mytracelight(logs: [level: :info])

      handler_name = :"mytracelight_allow_logs_test_#{System.unique_integer([:positive])}"

      handler_config = %{config: %{}}

      :ok = :logger.add_handler(handler_name, MyTraceLight.LoggerHandler, handler_config)

      on_exit(fn ->
        _ = :logger.remove_handler(handler_name)
      end)

      ctx
    end

    test "Logger.warning/1 from an allowed pid lands in the test's collector" do
      test_pid = self()
      done = make_ref()

      pid =
        spawn(fn ->
          receive do
            :go ->
              Logger.warning("hello from allowed pid")
              send(test_pid, done)
          end
        end)

      ref = Process.monitor(pid)

      assert :ok = MyTraceLightTest.allow_mytracelight_reports(self(), pid)

      send(pid, :go)
      assert_receive ^done, 5_000
      assert_receive {:DOWN, ^ref, :process, ^pid, _}, 5_000

      MyTraceLight.TelemetryProcessor.flush()
      MyTraceLight.TelemetryProcessor.flush(MyTraceLight.TelemetryProcessor)

      assert_mytracelight_log(:warn, "hello from allowed pid")
    end
  end

  describe "dedupe logic" do
    test "duplicate events are not captured by MyTraceLight.Test" do
      MyTraceLight.Test.setup_mytracelight(dedup_events: true)

      log =
        capture_log(fn ->
          for _ <- 1..10 do
            MyTraceLight.capture_message("This message should be deduplicated")
          end
        end)

      reports = MyTraceLightTest.pop_mytracelight_reports()
      assert length(reports) == 1

      dropped_count =
        ~r/Event dropped due to being a duplicate of a previously-captured event\./
        |> Regex.scan(log)
        |> length()

      assert dropped_count == 9
    end

    test "duplicate events are not captured when routed through TelemetryProcessor" do
      MyTraceLight.Test.setup_mytracelight(
        dedup_events: true,
        telemetry_processor_categories: [:error]
      )

      log =
        capture_log(fn ->
          for _ <- 1..10 do
            MyTraceLight.capture_message("Same message via TelemetryProcessor", result: :none)
          end
        end)

      reports = MyTraceLightTest.pop_mytracelight_reports()
      assert length(reports) == 1

      dropped_count =
        ~r/Event dropped due to being a duplicate of a previously-captured event\./
        |> Regex.scan(log)
        |> length()

      assert dropped_count == 9
    end
  end

  defp envelope(type, payload) do
    json_library = MyTraceLight.Config.json_library()

    {:ok, id_line} =
      MyTraceLight.JSON.encode(%{"event_id" => MyTraceLight.UUID.uuid4_hex()}, json_library)

    {:ok, header} = MyTraceLight.JSON.encode(%{"type" => type}, json_library)
    {:ok, item} = MyTraceLight.JSON.encode(payload, json_library)
    Enum.join([id_line, header, item], "\n")
  end
end
