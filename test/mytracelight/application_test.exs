defmodule MyTraceLight.ApplicationTest do
  use ExUnit.Case, async: false

  import MyTraceLight.TestHelpers

  import MyTraceLight.Test.Assertions,
    only: [assert_mytracelight_report: 2, find_mytracelight_report!: 2]

  require Logger

  describe "auto logger handler" do
    setup do
      on_exit(fn ->
        _ = :logger.remove_handler(:mytracelight_log_handler)
      end)
    end

    test "attaches :mytracelight_log_handler with defaults" do
      restart_mytracelight_with(dsn: "https://public@mytracelight.example.com/1", logs: [])

      assert {:ok, handler} = :logger.get_handler_config(:mytracelight_log_handler)
      assert handler.module == MyTraceLight.LoggerHandler
      assert handler.config.capture_log_messages == false
      assert handler.config.capture_level == :error
      assert handler.config.capture_metadata == []
      assert handler.config.capture_excluded_domains == [:cowboy]

      assert handler.config.logs_level == nil
      assert handler.config.logs_excluded_domains == []
      assert handler.config.logs_metadata == []
    end

    test "respects logs.capture_log_messages and logs.capture_level config" do
      restart_mytracelight_with(
        dsn: "https://public@mytracelight.example.com/1",
        logs: [capture_log_messages: true, capture_level: :warning]
      )

      assert {:ok, handler} = :logger.get_handler_config(:mytracelight_log_handler)
      assert handler.config.capture_log_messages == true
      assert handler.config.capture_level == :warning
    end

    test "respects logs.level config" do
      restart_mytracelight_with(
        dsn: "https://public@mytracelight.example.com/1",
        logs: [level: :warning]
      )

      assert {:ok, handler} = :logger.get_handler_config(:mytracelight_log_handler)
      assert handler.config.logs_level == :warning
    end

    test "respects logs.excluded_domains config" do
      restart_mytracelight_with(
        dsn: "https://public@mytracelight.example.com/1",
        logs: [excluded_domains: [:cowboy, :ranch]]
      )

      assert {:ok, handler} = :logger.get_handler_config(:mytracelight_log_handler)
      # :excluded_domains is for the logs feature; captured MyTraceLight event exclusions are
      # governed by the separate :capture_excluded_domains option.
      assert handler.config.capture_excluded_domains == [:cowboy]
      assert handler.config.logs_excluded_domains == [:cowboy, :ranch]
    end

    test "respects logs.capture_excluded_domains config" do
      restart_mytracelight_with(
        dsn: "https://public@mytracelight.example.com/1",
        logs: [capture_excluded_domains: [:cowboy, :ranch]]
      )

      assert {:ok, handler} = :logger.get_handler_config(:mytracelight_log_handler)
      assert handler.config.capture_excluded_domains == [:cowboy, :ranch]
    end

    test "respects logs.metadata config" do
      restart_mytracelight_with(
        dsn: "https://public@mytracelight.example.com/1",
        logs: [metadata: [:request_id, :user_id]]
      )

      assert {:ok, handler} = :logger.get_handler_config(:mytracelight_log_handler)
      # :metadata is for the logs feature; it must not leak into captured event metadata,
      # which is governed by the separate :capture_metadata option.
      assert handler.config.capture_metadata == []
      assert handler.config.logs_metadata == [:request_id, :user_id]
    end

    test "respects logs.capture_metadata config" do
      restart_mytracelight_with(
        dsn: "https://public@mytracelight.example.com/1",
        logs: [capture_metadata: [:request_id, :user_id]]
      )

      assert {:ok, handler} = :logger.get_handler_config(:mytracelight_log_handler)
      assert handler.config.capture_metadata == [:request_id, :user_id]
    end

    test "re-syncs the handler's capture config when restarted while already registered" do
      restart_mytracelight_with(
        dsn: "https://public@mytracelight.example.com/1",
        logs: [
          level: :info,
          excluded_domains: [:cowboy],
          metadata: [:trace_id],
          capture_metadata: [:request_id],
          capture_excluded_domains: [:cowboy]
        ]
      )

      assert {:ok, handler} = :logger.get_handler_config(:mytracelight_log_handler)
      assert handler.config.logs_level == :info
      assert handler.config.logs_excluded_domains == [:cowboy]
      assert handler.config.logs_metadata == [:trace_id]
      assert handler.config.capture_metadata == [:request_id]
      assert handler.config.capture_excluded_domains == [:cowboy]

      # Restart again WITHOUT removing the handler first. The handler survives the stop, so
      # the start path must re-sync the handler's frozen options to the new config.
      restart_mytracelight_with(
        dsn: "https://public@mytracelight.example.com/1",
        logs: [
          level: :warning,
          excluded_domains: [:ranch],
          metadata: :all,
          capture_metadata: [:request_id, :user_id],
          capture_excluded_domains: [:ranch]
        ]
      )

      assert {:ok, handler} = :logger.get_handler_config(:mytracelight_log_handler)
      assert handler.config.logs_level == :warning
      assert handler.config.logs_excluded_domains == [:ranch]
      assert handler.config.logs_metadata == :all
      assert handler.config.capture_metadata == [:request_id, :user_id]
      assert handler.config.capture_excluded_domains == [:ranch]
    end

    test "does not attach the handler when :logs is not configured" do
      restart_mytracelight_with(dsn: "https://public@mytracelight.example.com/1")

      assert {:error, {:not_found, :mytracelight_log_handler}} =
               :logger.get_handler_config(:mytracelight_log_handler)
    end

    test "removes the auto-handler when :logs becomes nil" do
      restart_mytracelight_with(dsn: "https://public@mytracelight.example.com/1", logs: [])
      assert {:ok, _} = :logger.get_handler_config(:mytracelight_log_handler)

      restart_mytracelight_with(dsn: "https://public@mytracelight.example.com/1", logs: nil)

      assert {:error, {:not_found, :mytracelight_log_handler}} =
               :logger.get_handler_config(:mytracelight_log_handler)
    end

    test "skips auto-handler when a MyTraceLight.LoggerHandler is already registered" do
      existing_handler = :"existing_mytracelight_handler_#{System.unique_integer([:positive])}"

      :ok =
        :logger.add_handler(existing_handler, MyTraceLight.LoggerHandler, %{
          config: %{}
        })

      on_exit(fn ->
        _ = :logger.remove_handler(existing_handler)
      end)

      restart_mytracelight_with(dsn: "https://public@mytracelight.example.com/1", logs: [])

      assert {:error, {:not_found, :mytracelight_log_handler}} =
               :logger.get_handler_config(:mytracelight_log_handler)

      assert {:ok, _} = :logger.get_handler_config(existing_handler)
    end

    test "removes auto-handler when a user adds their own MyTraceLight.LoggerHandler after startup" do
      restart_mytracelight_with(dsn: "https://public@mytracelight.example.com/1", logs: [])
      assert {:ok, _} = :logger.get_handler_config(:mytracelight_log_handler)

      user_handler = :"user_mytracelight_handler_#{System.unique_integer([:positive])}"

      on_exit(fn ->
        _ = :logger.remove_handler(user_handler)
      end)

      :ok = :logger.add_handler(user_handler, MyTraceLight.LoggerHandler, %{config: %{}})

      assert {:ok, _} = :logger.get_handler_config(user_handler)

      wait_until(fn ->
        match?(
          {:error, {:not_found, :mytracelight_log_handler}},
          :logger.get_handler_config(:mytracelight_log_handler)
        )
      end)

      assert {:error, {:not_found, :mytracelight_log_handler}} =
               :logger.get_handler_config(:mytracelight_log_handler)
    end

    test "keeps auto-handler when a user adds a MyTraceLight.LoggerHandler with invalid config" do
      restart_mytracelight_with(dsn: "https://public@mytracelight.example.com/1", logs: [])
      assert {:ok, _} = :logger.get_handler_config(:mytracelight_log_handler)

      user_handler = :"user_mytracelight_handler_#{System.unique_integer([:positive])}"

      assert {:error, _reason} =
               :logger.add_handler(user_handler, MyTraceLight.LoggerHandler, %{
                 config: %{sync_threshold: 10, discard_threshold: 20}
               })

      assert {:ok, _} = :logger.get_handler_config(:mytracelight_log_handler)
      assert {:error, {:not_found, ^user_handler}} = :logger.get_handler_config(user_handler)
    end

    test "auto-handler sends logs to MyTraceLight" do
      bypass = Bypass.open()
      ref = setup_bypass_envelope_collector(bypass, type: "log")

      restart_mytracelight_with(
        dsn: "http://public:secret@localhost:#{bypass.port}/1",
        test_mode: false,
        traces_sample_rate: 0.0,
        logs: [level: :warning],
        finch_request_opts: [receive_timeout: 2_000]
      )

      Logger.warning("Auto-handler integration test message")
      assert :ok = Application.stop(:mytracelight)

      assert [%{"items" => logs}] = collect_mytracelight_logs(ref, 1)

      find_mytracelight_report!(logs,
        level: "warn",
        body: "Auto-handler integration test message"
      )
    end
  end

  describe "graceful shutdown" do
    setup context do
      bypass = Bypass.open()

      restart_mytracelight_with(
        dsn: "http://public:secret@localhost:#{bypass.port}/1",
        test_mode: false,
        traces_sample_rate: 0.0,
        logs: if(context[:capture_logs], do: [level: :warning]),
        telemetry_processor_categories: [:error, :log],
        finch_request_opts: [receive_timeout: 2_000]
      )

      collector_opts =
        if context[:capture_logs], do: [type: ["log", "trace_metric"]], else: []

      %{bypass: bypass, ref: setup_bypass_envelope_collector(bypass, collector_opts)}
    end

    @tag capture_logs: true
    test "delivers pending logs and metrics on application stop", %{ref: ref} do
      Logger.warning("pending at shutdown")
      MyTraceLight.Metrics.gauge("shutdown.metric", 42)
      assert collect_envelopes(ref, 1, timeout: 0) == []

      assert :ok = Application.stop(:mytracelight)

      envelopes = collect_envelopes(ref, 2)
      assert [%{"items" => logs}] = extract_log_items(envelopes)
      assert [%{"items" => metrics}] = extract_metric_items(envelopes)
      find_mytracelight_report!(logs, level: "warn", body: "pending at shutdown")
      assert_mytracelight_report(metrics, type: "gauge", name: "shutdown.metric", value: 42)
    end

    test "waits for pending requests before completing shutdown", %{bypass: bypass} do
      owner = self()

      setup_bypass_envelope_collector(bypass,
        response: fn conn, body ->
          if body =~ "active at shutdown" or body =~ "queued at shutdown" do
            hold_response(conn, owner, body)
          else
            successful_response(conn)
          end
        end
      )

      MyTraceLight.capture_message("active at shutdown", result: :none)
      assert_receive {:request_started, first_handler, first_body}

      MyTraceLight.capture_message("queued at shutdown", result: :none)
      task = Task.async(fn -> Application.stop(:mytracelight) end)

      try do
        assert Task.yield(task, 50) == nil
        send(first_handler, :release)

        assert_receive {:request_started, second_handler, second_body}

        try do
          assert Task.yield(task, 50) == nil
        after
          send(second_handler, :release)
        end

        assert :ok = Task.await(task)
        assert [first] = extract_events([decode_envelope!(first_body)])
        assert [second] = extract_events([decode_envelope!(second_body)])
        assert_mytracelight_report(first, message: %{formatted: "active at shutdown"})
        assert_mytracelight_report(second, message: %{formatted: "queued at shutdown"})
      after
        send(first_handler, :release)
      end
    end

    test "allows shutdown to finish after five seconds without an HTTP response", %{
      bypass: bypass
    } do
      owner = self()
      MyTraceLight.put_config(:finch_request_opts, receive_timeout: 10_000)

      setup_bypass_envelope_collector(bypass,
        response: fn conn, body ->
          if body =~ ~s("type":"trace_metric") do
            # Shutdown is expected to close this connection before a response arrives.
            Bypass.pass(bypass)
            hold_response(conn, owner)
          else
            successful_response(conn)
          end
        end
      )

      MyTraceLight.Metrics.gauge("shutdown.metric", 42)
      started_at = System.monotonic_time(:millisecond)
      task = Task.async(fn -> Application.stop(:mytracelight) end)
      assert_receive {:request_started, handler}

      try do
        assert :ok = Task.await(task, 7_000)
        assert System.monotonic_time(:millisecond) - started_at >= 5_000
      after
        send(handler, :release)
      end
    end

    test "still stops when MyTraceLight responds with an HTTP error", %{bypass: bypass} do
      ref =
        setup_bypass_envelope_collector(bypass,
          type: "trace_metric",
          response: fn conn, body ->
            if body =~ ~s("type":"trace_metric") do
              Plug.Conn.resp(conn, 500, "unavailable")
            else
              successful_response(conn)
            end
          end
        )

      MyTraceLight.Metrics.gauge("shutdown.metric", 42)
      assert :ok = Application.stop(:mytracelight)

      assert [%{"items" => metrics}] = collect_mytracelight_metric_items(ref, 1)
      assert_mytracelight_report(metrics, name: "shutdown.metric", value: 42)
    end
  end

  describe "runtime metrics" do
    test "the handler is not attached by default" do
      restart_mytracelight_with([])

      refute runtime_metrics_attached?()
    end

    test "the handler is attached when runtime metrics are enabled" do
      restart_mytracelight_with(metrics: [runtime: [enabled: true]])

      assert runtime_metrics_attached?()
    end

    test "the scheduler poller is not started by default" do
      restart_mytracelight_with([])

      refute Process.whereis(MyTraceLight.Metrics.Runtime)
    end

    test "the scheduler poller is started when runtime metrics are enabled" do
      restart_mytracelight_with(metrics: [runtime: [enabled: true]])

      assert is_pid(Process.whereis(MyTraceLight.Metrics.Runtime))
    end

    test "the handler is detached when the application stops" do
      restart_mytracelight_with(metrics: [runtime: [enabled: true]])
      assert runtime_metrics_attached?()

      assert :ok = Application.stop(:mytracelight)

      refute runtime_metrics_attached?()
    end
  end

  defp runtime_metrics_attached? do
    [:vm, :memory]
    |> :telemetry.list_handlers()
    |> Enum.any?(&(&1.id == "mytracelight-runtime-metrics"))
  end

  defp hold_response(conn, owner) do
    send(owner, {:request_started, self()})

    receive do
      :release -> Plug.Conn.resp(conn, 200, "{}")
    after
      10_000 -> Plug.Conn.resp(conn, 500, "response was not released")
    end
  end

  defp hold_response(conn, owner, body) do
    send(owner, {:request_started, self(), body})

    receive do
      :release -> successful_response(conn)
    after
      10_000 -> Plug.Conn.resp(conn, 500, "response was not released")
    end
  end

  defp successful_response(conn) do
    Plug.Conn.resp(conn, 200, ~s({"id":"#{MyTraceLight.UUID.uuid4_hex()}"}))
  end

  defp restart_mytracelight_with(config) do
    Application.stop(:mytracelight)

    originals =
      for {key, val} <- config do
        original = Application.get_env(:mytracelight, key)
        Application.put_env(:mytracelight, key, val)
        {key, original}
      end

    ExUnit.Callbacks.on_exit(fn ->
      Application.stop(:mytracelight)

      for {key, original} <- originals do
        if original do
          Application.put_env(:mytracelight, key, original)
        else
          Application.delete_env(:mytracelight, key)
        end
      end

      Application.ensure_all_started(:mytracelight)
    end)

    {:ok, _} = Application.ensure_all_started(:mytracelight)
  end
end
