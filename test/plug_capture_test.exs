defmodule MyTraceLight.PlugCaptureTest do
  use MyTraceLight.Case

  @moduletag send_result: :none

  import ExUnit.CaptureLog
  import Plug.Test

  import MyTraceLight.Test.Assertions
  import MyTraceLight.TestHelpers

  alias MyTraceLight.Test, as: MyTraceLightTest

  defmodule PhoenixController do
    use Phoenix.Controller, formats: []

    def error(_conn, _params), do: raise("PhoenixError")
    def exit(_conn, _params), do: exit(:test)
    def throw(_conn, _params), do: throw(:test)
    def action_clause_error(conn, %{"required_param" => true}), do: conn
    def assigns(conn, _params), do: _test = conn.assigns2.test

    def unreportable_attachment(_conn, _params) do
      MyTraceLight.Context.add_attachment(%MyTraceLight.Attachment{
        filename: "broken.txt",
        data: :not_a_binary
      })

      raise "PhoenixError"
    end

    def action_clause_error_without_conn(_conn, _params) do
      raise Phoenix.ActionClauseError,
        module: __MODULE__,
        function: :action_clause_error_without_conn,
        arity: 2,
        args: [%{"password" => "secret"}],
        clauses: nil,
        kind: :def
    end
  end

  defmodule PhoenixRouter do
    use Phoenix.Router

    get "/error_route", PhoenixController, :error
    get "/exit_route", PhoenixController, :exit
    get "/throw_route", PhoenixController, :throw
    get "/action_clause_error", PhoenixController, :action_clause_error

    get "/action_clause_error_without_conn",
        PhoenixController,
        :action_clause_error_without_conn

    get "/assigns_route", PhoenixController, :assigns
    get "/unreportable_attachment_route", PhoenixController, :unreportable_attachment
    get "/reset_password/:token", PhoenixController, :action_clause_error
    get "/verify/:secret", PhoenixController, :action_clause_error
  end

  defmodule PhoenixEndpoint do
    use MyTraceLight.PlugCapture
    use Phoenix.Endpoint, otp_app: :mytracelight
    use Plug.Debugger, otp_app: :mytracelight

    json_mod = if Code.ensure_loaded?(JSON), do: JSON, else: Jason

    plug Plug.Parsers, parsers: [:json], pass: ["*/*"], json_decoder: json_mod
    plug MyTraceLight.PlugContext
    plug PhoenixRouter
  end

  defmodule Scrubber do
    def scrub_conn(conn) do
      conn
    end
  end

  defmodule PhoenixEndpointWithScrubber do
    use MyTraceLight.PlugCapture, scrubber: {Scrubber, :scrub_conn, []}
    use Phoenix.Endpoint, otp_app: :mytracelight
    use Plug.Debugger, otp_app: :mytracelight

    json_mod = if Code.ensure_loaded?(JSON), do: JSON, else: Jason

    plug Plug.Parsers, parsers: [:json], pass: ["*/*"], json_decoder: json_mod
    plug MyTraceLight.PlugContext
    plug PhoenixRouter
  end

  defmodule FailingScrubber do
    def scrub_conn(_conn), do: raise("scrubber bug")
  end

  defmodule PhoenixEndpointWithFailingScrubber do
    use MyTraceLight.PlugCapture, scrubber: {FailingScrubber, :scrub_conn, []}
    use Phoenix.Endpoint, otp_app: :mytracelight
    use Plug.Debugger, otp_app: :mytracelight

    json_mod = if Code.ensure_loaded?(JSON), do: JSON, else: Jason

    plug Plug.Parsers, parsers: [:json], pass: ["*/*"], json_decoder: json_mod
    plug MyTraceLight.PlugContext
    plug PhoenixRouter
  end

  defmodule CustomBodyScrubber do
    def scrub(_conn), do: %{"scrubbed_by" => "custom_body_scrubber"}
  end

  defmodule PhoenixEndpointWithCustomPlugContext do
    use MyTraceLight.PlugCapture
    use Phoenix.Endpoint, otp_app: :mytracelight
    use Plug.Debugger, otp_app: :mytracelight

    json_mod = if Code.ensure_loaded?(JSON), do: JSON, else: Jason

    plug Plug.Parsers, parsers: [:json], pass: ["*/*"], json_decoder: json_mod
    plug MyTraceLight.PlugContext, body_scrubber: {CustomBodyScrubber, :scrub}
    plug PhoenixRouter
  end

  defmodule PathUrlScrubber do
    def scrub_url(conn) do
      conn
      |> Plug.Conn.request_url()
      |> MyTraceLight.Scrubber.scrub_url(keys: ["token"])
      |> String.replace(
        ~r{/reset_password/[^/?]+},
        "/reset_password/#{MyTraceLight.Scrubber.scrubbed_value()}"
      )
    end
  end

  defmodule PhoenixEndpointWithUrlScrubber do
    use MyTraceLight.PlugCapture
    use Phoenix.Endpoint, otp_app: :mytracelight
    use Plug.Debugger, otp_app: :mytracelight

    json_mod = if Code.ensure_loaded?(JSON), do: JSON, else: Jason

    plug Plug.Parsers, parsers: [:json], pass: ["*/*"], json_decoder: json_mod
    plug MyTraceLight.PlugContext, url_scrubber: {PathUrlScrubber, :scrub_url}
    plug PhoenixRouter
  end

  setup do
    MyTraceLightTest.setup_mytracelight()
  end

  describe "with a Plug application" do
    test "sends error to MyTraceLight and uses MyTraceLight.PlugContext to fill in context" do
      assert_raise(Plug.Conn.WrapperError, "** (RuntimeError) Error", fn ->
        conn(:get, "/error_route")
        |> call_plug_app()
      end)

      assert_mytracelight_report(:event,
        request: %{
          url: "http://www.example.com/error_route",
          method: "GET",
          query_string: "",
          data: %{}
        }
      )
    end

    test "sends throws to MyTraceLight" do
      catch_throw(conn(:get, "/throw_route") |> call_plug_app())

      assert_mytracelight_report(:event, [])
    end

    test "sends exits to MyTraceLight" do
      catch_exit(conn(:get, "/exit_route") |> call_plug_app())

      assert_mytracelight_report(:event, [])
    end

    test "does not send error on unmatched routes", %{bypass: _bypass} do
      assert_raise FunctionClauseError, ~r/no function clause matching/, fn ->
        conn(:get, "/not_found")
        |> call_plug_app()
      end
    end

    test "can render feedback form" do
      conn = conn(:get, "/error_route")

      assert_raise Plug.Conn.WrapperError, "** (RuntimeError) Error", fn ->
        call_plug_app(conn)
      end

      assert_mytracelight_report(:event, [])

      assert_received {:plug_conn, :sent}
      {event_id, _} = MyTraceLight.get_last_event_id_and_source()
      assert {500, _headers, body} = sent_resp(conn)
      assert body =~ "mytracelight.my.id/cdn/js/1.0.0/bundle.min.js"
      assert body =~ event_id
      assert body =~ ~s{"title":"Testing"}
    end
  end

  describe "with a Phoenix endpoint" do
    @describetag :capture_log

    setup do
      Application.put_env(:mytracelight, PhoenixEndpoint,
        render_errors: [view: MyTraceLight.ErrorView, accepts: ~w(html)]
      )

      pid = start_supervised!(PhoenixEndpoint)
      Process.link(pid)

      :ok
    end

    test "reports raised exceptions" do
      assert_raise RuntimeError, "PhoenixError", fn ->
        conn(:get, "/error_route")
        |> call_phoenix_endpoint()
      end

      event =
        assert_mytracelight_report(:event,
          culprit: "MyTraceLight.PlugCaptureTest.PhoenixController.error/2"
        )

      assert [exception] = event.exception
      assert exception.type == "RuntimeError"
      assert exception.value == "PhoenixError"
    end

    @tag send_result: :sync
    test "raises the application's exception unchanged when capturing it fails", %{bypass: bypass} do
      ref = MyTraceLightTest.setup_bypass_envelope_collector(bypass)

      log =
        capture_mytracelight_log(fn ->
          assert_raise RuntimeError, "PhoenixError", fn ->
            conn(:get, "/unreportable_attachment_route")
            |> call_phoenix_endpoint()
          end
        end)

      refute_receive {:bypass_envelope, ^ref, _body}, 200

      assert log =~
               ~r/domain=(\w+\.)*mytracelight \[error\]\s+MyTraceLight failed to capture an exception from Plug/
    end

    test "reports exits" do
      catch_exit(conn(:get, "/exit_route") |> call_phoenix_endpoint())

      assert_mytracelight_report(:event,
        culprit: "MyTraceLight.PlugCaptureTest.PhoenixController.exit/2",
        message: %{formatted: "Uncaught exit - :test"}
      )
    end

    test "reports throws" do
      catch_throw(conn(:get, "/throw_route") |> call_phoenix_endpoint())

      assert_mytracelight_report(:event,
        culprit: "MyTraceLight.PlugCaptureTest.PhoenixController.throw/2",
        message: %{formatted: "Uncaught throw - :test"}
      )
    end

    test "does not send Phoenix.Router.NoRouteError" do
      conn(:get, "/not_found")
      |> call_phoenix_endpoint()
    end

    test "scrubs Phoenix.ActionClauseError" do
      assert_raise Phoenix.ActionClauseError, fn ->
        conn(:get, "/action_clause_error?password=secret")
        |> Plug.Conn.put_req_header("authorization", "yes")
        |> call_phoenix_endpoint()
      end

      event =
        assert_mytracelight_report(:event,
          culprit: "MyTraceLight.PlugCaptureTest.PhoenixController.action_clause_error/2"
        )

      assert [exception] = event.exception
      assert exception.type == "Phoenix.ActionClauseError"
      assert exception.value =~ ~s(params: %{"password" => "[Filtered]"})

      refute exception.value =~ ~s(query_string: "password=secret"),
             "query_string leaked into exception value: #{exception.value}"

      assert [_arg1, arg2] = String.split(exception.value, ~r/#\s*2\s*\n/, parts: 2)
      refute arg2 =~ "secret", "non-conn params arg leaked into exception value: #{arg2}"
    end

    test "retains allow-listed conn.private metadata when scrubbing ActionClauseError" do
      # The embedded conn's :private map is reduced to the allow-list: Phoenix
      # routing metadata is high-signal for triage and must survive, while
      # non-allow-listed entries (e.g. the per-router pipeline key) are dropped.
      assert_raise Phoenix.ActionClauseError, fn ->
        conn(:get, "/action_clause_error?password=secret")
        |> call_phoenix_endpoint()
      end

      event =
        assert_mytracelight_report(:event,
          culprit: "MyTraceLight.PlugCaptureTest.PhoenixController.action_clause_error/2"
        )

      assert [exception] = event.exception

      # Sensitive data is still scrubbed (proves the scrubber ran)...
      assert exception.value =~ ~s(params: %{"password" => "[Filtered]"})

      # ...routing metadata in the allow-list survives...
      assert exception.value =~ "phoenix_controller"
      assert exception.value =~ "MyTraceLight.PlugCaptureTest.PhoenixController"
      assert exception.value =~ "phoenix_action"
      assert exception.value =~ ":action_clause_error"

      # ...but non-allow-listed private entries are dropped. Phoenix stores a
      # per-router pipeline list under the router module key; it is not in the
      # allow-list, so it must not appear in the reported conn.
      refute exception.value =~ "MyTraceLight.PlugCaptureTest.PhoenixRouter => []"
    end

    test "scrubs Phoenix.ActionClauseError using PlugContext-configured body_scrubber" do
      Application.put_env(:mytracelight, PhoenixEndpointWithCustomPlugContext,
        render_errors: [view: MyTraceLight.ErrorView, accepts: ~w(html)]
      )

      pid = start_supervised!(PhoenixEndpointWithCustomPlugContext)
      Process.link(pid)

      assert_raise Phoenix.ActionClauseError, fn ->
        conn(:get, "/action_clause_error?password=secret")
        |> Plug.run([{PhoenixEndpointWithCustomPlugContext, []}])
      end

      event =
        assert_mytracelight_report(:event,
          culprit: "MyTraceLight.PlugCaptureTest.PhoenixController.action_clause_error/2"
        )

      assert [exception] = event.exception
      assert exception.type == "Phoenix.ActionClauseError"

      assert exception.value =~ ~s("scrubbed_by" => "custom_body_scrubber"),
             """
             expected the embedded conn's params to be scrubbed by the user-configured \
             body_scrubber from MyTraceLight.PlugContext, but got:

             #{exception.value}
             """
    end

    test "applies the PlugContext body_scrubber to the non-conn params arg too" do
      Application.put_env(:mytracelight, PhoenixEndpointWithCustomPlugContext,
        render_errors: [view: MyTraceLight.ErrorView, accepts: ~w(html)]
      )

      pid = start_supervised!(PhoenixEndpointWithCustomPlugContext)
      Process.link(pid)

      # "ssn" is not a default-sensitive key, so only the user-configured
      # body_scrubber (which replaces the params wholesale) hides it. Scrubbing
      # the standalone params arg with the default key list would leak it.
      assert_raise Phoenix.ActionClauseError, fn ->
        conn(:get, "/action_clause_error?ssn=123-45-6789")
        |> Plug.run([{PhoenixEndpointWithCustomPlugContext, []}])
      end

      event =
        assert_mytracelight_report(:event,
          culprit: "MyTraceLight.PlugCaptureTest.PhoenixController.action_clause_error/2"
        )

      assert [exception] = event.exception

      assert [_arg1, arg2] = String.split(exception.value, ~r/#\s*2\s*\n/, parts: 2)

      assert arg2 =~ ~s("scrubbed_by" => "custom_body_scrubber"),
             "expected the non-conn params arg to honor the configured body_scrubber, got: #{arg2}"

      refute arg2 =~ "123-45-6789", "ssn leaked through the non-conn params arg: #{arg2}"
    end

    test "raises the application's exception when the :scrubber fails" do
      Application.put_env(:mytracelight, PhoenixEndpointWithFailingScrubber,
        render_errors: [view: MyTraceLight.ErrorView, accepts: ~w(html)]
      )

      pid = start_supervised!(PhoenixEndpointWithFailingScrubber)
      Process.link(pid)

      log =
        capture_mytracelight_log(fn ->
          assert_raise Phoenix.ActionClauseError, fn ->
            conn(:get, "/action_clause_error?password=secret")
            |> Plug.run([{PhoenixEndpointWithFailingScrubber, []}])
          end
        end)

      event =
        assert_mytracelight_report(:event,
          culprit: "MyTraceLight.PlugCaptureTest.PhoenixController.action_clause_error/2"
        )

      assert [exception] = event.exception
      assert exception.type == "Phoenix.ActionClauseError"
      assert exception.value =~ ~s(params: %{"password" => "[Filtered]"})
      refute exception.value =~ ~s(query_string: "password=secret")

      assert log =~ ~r/domain=(\w+\.)*mytracelight \[error\]\s+:scrubber callback failed/
    end

    test "scrubs the args of an action clause error that holds no conn" do
      assert_raise Phoenix.ActionClauseError, fn ->
        conn(:get, "/action_clause_error_without_conn")
        |> call_phoenix_endpoint()
      end

      event =
        assert_mytracelight_report(:event,
          culprit:
            "MyTraceLight.PlugCaptureTest.PhoenixController.action_clause_error_without_conn/2"
        )

      assert [exception] = event.exception
      assert exception.type == "Phoenix.ActionClauseError"
      assert exception.value =~ ~s(%{"password" => "[Filtered]"})
      refute exception.value =~ "secret"
    end

    test "can render feedback form in Phoenix ErrorView" do
      conn = conn(:get, "/error_route")

      assert_raise RuntimeError, "PhoenixError", fn -> call_phoenix_endpoint(conn) end

      assert_mytracelight_report(:event, [])

      {event_id, _} = MyTraceLight.get_last_event_id_and_source()

      assert_received {:plug_conn, :sent}
      assert {500, _headers, body} = sent_resp(conn)
      assert body =~ "mytracelight.my.id/cdn/js/1.0.0/bundle.min.js"
      assert body =~ event_id
      assert body =~ ~s{"title":"Testing"}
    end

    test "handles Erlang error in Plug.Conn.WrapperError" do
      assert_raise KeyError, fn ->
        conn(:get, "/assigns_route")
        |> Plug.Conn.put_req_header("throw", "throw")
        |> call_phoenix_endpoint()
      end

      assert_mytracelight_report(:event,
        culprit: "MyTraceLight.PlugCaptureTest.PhoenixController.assigns/2"
      )
    end

    test "modifies conn with custom scrubber" do
      Application.put_env(:mytracelight, PhoenixEndpointWithScrubber,
        render_errors: [view: MyTraceLight.ErrorView, accepts: ~w(html)]
      )

      pid = start_supervised!(PhoenixEndpointWithScrubber)
      Process.link(pid)

      assert_raise RuntimeError, "PhoenixError", fn ->
        conn(:get, "/error_route")
        |> Plug.run([{PhoenixEndpointWithScrubber, []}])
      end

      event =
        assert_mytracelight_report(:event,
          culprit: "MyTraceLight.PlugCaptureTest.PhoenixController.error/2"
        )

      assert [exception] = event.exception
      assert exception.type == "RuntimeError"
      assert exception.value == "PhoenixError"
    end
  end

  describe "credentials in a conn captured into stacktrace frame vars" do
    @describetag :capture_log

    @token "SEKRIT-TOKEN-VALUE"
    @redacted MyTraceLight.Scrubber.scrubbed_value()

    setup %{bypass: bypass} do
      Application.put_env(:mytracelight, PhoenixEndpointWithUrlScrubber,
        render_errors: [view: MyTraceLight.ErrorView, accepts: ~w(html)]
      )

      Application.put_env(:mytracelight, PhoenixEndpoint,
        render_errors: [view: MyTraceLight.ErrorView, accepts: ~w(html)]
      )

      for endpoint <- [PhoenixEndpointWithUrlScrubber, PhoenixEndpoint] do
        endpoint |> start_supervised!() |> Process.link()
      end

      %{ref: MyTraceLightTest.setup_bypass_envelope_collector(bypass, type: "event")}
    end

    test "redacts a path segment the url scrubber redacts", %{ref: ref} do
      assert_raise Phoenix.ActionClauseError, fn ->
        conn(:get, "/reset_password/#{@token}")
        |> Plug.run([{PhoenixEndpointWithUrlScrubber, []}])
      end

      assert [%{"exception" => [%{"value" => value}]}] =
               MyTraceLightTest.collect_mytracelight_events(ref, 1)

      assert value =~ ~s(request_path: "/reset_password/#{@redacted}")
      assert value =~ ~s(path_info: ["reset_password", "#{@redacted}"])
    end

    test "redacts a query parameter the url scrubber redacts", %{ref: ref} do
      assert_raise Phoenix.ActionClauseError, fn ->
        conn(:get, "/reset_password/whatever?token=#{@token}")
        |> Plug.run([{PhoenixEndpointWithUrlScrubber, []}])
      end

      assert [%{"exception" => [%{"value" => value}]}] =
               MyTraceLightTest.collect_mytracelight_events(ref, 1)

      assert value =~ ~s(query_string: "token=#{@redacted}")
    end

    test "redacts a route parameter named like a credential", %{ref: ref} do
      assert_raise Phoenix.ActionClauseError, fn ->
        conn(:get, "/verify/#{@token}") |> call_phoenix_endpoint()
      end

      assert [%{"exception" => [%{"value" => value}]}] =
               MyTraceLightTest.collect_mytracelight_events(ref, 1)

      assert value =~ ~s(path_params: %{"secret" => "#{@redacted}"})
    end

    test "redacts a query parameter whose name contains a sensitive term", %{ref: ref} do
      assert_raise Phoenix.ActionClauseError, fn ->
        conn(:get, "/action_clause_error?Reset-Token=#{@token}") |> call_phoenix_endpoint()
      end

      assert [%{"exception" => [%{"value" => value}]}] =
               MyTraceLightTest.collect_mytracelight_events(ref, 1)

      refute value =~ @token
    end

    test "redacts a query parameter listed in the configured param keys", %{ref: ref} do
      put_test_config(scrubber: [param_keys: ["internal_ref"]])

      assert_raise Phoenix.ActionClauseError, fn ->
        conn(:get, "/action_clause_error?internal_ref=#{@token}") |> call_phoenix_endpoint()
      end

      assert [%{"exception" => [%{"value" => value}]}] =
               MyTraceLightTest.collect_mytracelight_events(ref, 1)

      refute value =~ @token
    end
  end

  defp call_plug_app(conn), do: Plug.run(conn, [{MyTraceLight.ExamplePlugApplication, []}])

  defp call_phoenix_endpoint(conn), do: Plug.run(conn, [{PhoenixEndpoint, []}])

  defp capture_mytracelight_log(fun), do: capture_log([metadata: [:domain]], fun)
end
