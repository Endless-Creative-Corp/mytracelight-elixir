defmodule MyTraceLight.PlugCapture do
  @moduledoc """
  Ensures proper error reporting for Plug applications that use Cowboy.

  It is intended for usage with `MyTraceLight.PlugContext`, which adds relevant request
  metadata to the MyTraceLight context before errors are captured.

  > #### Only for Cowboy {: .info}
  >
  > `MyTraceLight.PlugCapture` is only recommended for Cowboy applications.
  > For applications running on Bandit, which is the most recent default webserver
  > in Phoenix, `MyTraceLight.PlugContext` should be enough, and using `MyTraceLight.PlugCapture`
  > might result in duplicate errors.

  ## Usage

  ### With Phoenix

  In a Phoenix application, it is important to use this module **before**
  the Phoenix endpoint itself. It should be added to your `endpoint.ex` file:

      defmodule MyApp.Endpoint
        use MyTraceLight.PlugCapture
        use Phoenix.Endpoint, otp_app: :my_app

        # ...
      end

  ### With Plug

  In a Plug application, you can add this module *below* your router:

      defmodule MyApp.PlugRouter do
        use Plug.Router
        use MyTraceLight.PlugCapture

        # ...
      end

  > #### `use MyTraceLight.PlugCapture` {: .info}
  >
  > When you `use MyTraceLight.PlugCapture`, MyTraceLight overrides your `c:Plug.call/2` callback
  > and adds capturing errors and reporting to MyTraceLight. You can still re-override
  > that callback after `use MyTraceLight.PlugCapture` if you need to.

  ## Scrubbing Sensitive Data

  > #### Since v9.1.0 {: .neutral}
  >
  > Scrubbing sensitive data in `MyTraceLight.PlugCapture` is available since v9.1.0
  > of this library.

  Like `MyTraceLight.PlugContext`, this module also supports scrubbing sensitive data
  out of errors. However, this module has to do some *guessing* to figure
  out if there are `Plug.Conn` structs to scrub. Right now, the strategy we
  use follows these steps:

    1. if the error is `Phoenix.ActionClauseError`, we scrub the `Plug.Conn` in the
      `args` field of that exception, and mirror that conn's scrubbed params onto the
      action's standalone params argument so both are redacted consistently

  Scrubbing goes through the same `MyTraceLight.Scrubber` implementation as
  `MyTraceLight.PlugContext`, so it honors the per-field scrubbers (`:body_scrubber`,
  `:header_scrubber`, `:cookie_scrubber`, `:url_scrubber`) configured on
  `MyTraceLight.PlugContext` for the current request.

  Otherwise, we don't perform any scrubbing. To configure scrubbing, you can use the
  `:scrubber` option (see below).

  ## Options

    * `:scrubber` (since v9.1.0) - a term of type `{module, function, args}` that
      will be invoked to scrub sensitive data from `Plug.Conn` structs. The
      `Plug.Conn` struct is prepended to `args` before invoking the function,
      so that the final function will be called as `apply(module, function, [conn | args])`.
      The function must return a `Plug.Conn` struct; if it returns anything else,
      or if it crashes, scrubbing falls back to the built-in scrubber (see
      *Crashing Callbacks* below). By default, the built-in
      scrubber delegates to `MyTraceLight.Scrubber.scrub/1`, which honors any
      `:body_scrubber`, `:header_scrubber`, `:cookie_scrubber`, or
      `:url_scrubber` opts configured on `MyTraceLight.PlugContext` for the current
      request. When no `MyTraceLight.PlugContext` has run, falls back to the
      defaults defined by `MyTraceLight.Scrubber.scrub/2`:

      * scrubs *all* cookies (`cookies` and `req_cookies`)
      * drops sensitive request headers (`authorization`, `authentication`, `cookie`)
      * scrubs `params` and `body_params` through the configured `body_scrubber`
        (defaulting to the sensitive params in `MyTraceLight.Scrubber.default_param_keys/0`; a
        `nil` `body_scrubber` empties both), and scrubs the same sensitive params
        in `query_params` and `path_params`
      * derives `request_path`, `path_info` and `query_string` from the URL the
        configured `url_scrubber` returns, so a scrubber that redacts a path
        segment redacts it here too; `query_string` is scrubbed against the
        sensitive params either way
      * clears `assigns` (where auth libraries store user structs and tokens)
      * reduces `private` to an allow-list of framework metadata, dropping
        everything else (notably the decoded session under `:plug_session`);
        configurable via the `scrubber: [conn_private_allow_list: ...]` option

  ## Crashing Callbacks

  *Available since 14.0.0.*

  If anything in the capture path raises, throws, or exits - the `:scrubber`
  callback, the scrubbing of the exception, or the reporting itself - this
  module still re-raises **the application's original exception, unchanged**.
  Only the reporting degrades, and only as far as the failure forces:

  | Failure | What MyTraceLight still reports |
  | --- | --- |
  | The `:scrubber` crashes, or returns something other than a `Plug.Conn` | The event, with the conn scrubbed by the built-in scrubber, `MyTraceLight.Scrubber.scrub/1` |
  | Scrubbing a `Phoenix.ActionClauseError` fails for any other reason | The event, with each of the exception's arguments scrubbed on its own, without mirroring the conn's scrubbed params onto the action's params argument |
  | Capturing the event itself fails | Nothing - the error-level log is the only record of the error |

  See the [*Crashing Callbacks*](`m:MyTraceLight#module-crashing-callbacks`) section of
  the `MyTraceLight` documentation for how the failure is logged and why a crashed
  scrubber sends data that only it was dropping.
  """
  defmacro __using__(opts) do
    quote do
      opts = unquote(opts)
      default_scrubber = {unquote(__MODULE__), :default_scrubber, []}

      scrubber =
        case Keyword.get(opts, :scrubber, default_scrubber) do
          {mod, fun, args} = scrubber when is_atom(mod) and is_atom(fun) and is_list(args) ->
            scrubber

          other ->
            raise ArgumentError,
                  "expected :scrubber to be a {module, function, args} tuple, got: #{inspect(other)}"
        end

      @__mytracelight_scrubber scrubber

      @before_compile MyTraceLight.PlugCapture
    end
  end

  defmacro __before_compile__(_env) do
    quote do
      defoverridable call: 2

      def call(conn, opts) do
        try do
          super(conn, opts)
        rescue
          err in Plug.Conn.WrapperError ->
            exception = Exception.normalize(:error, err.reason, err.stack)

            :ok =
              MyTraceLight.PlugCapture.__capture_exception__(exception, err.stack, @__mytracelight_scrubber)

            Plug.Conn.WrapperError.reraise(err)

          exc ->
            :ok =
              MyTraceLight.PlugCapture.__capture_exception__(exc, __STACKTRACE__, @__mytracelight_scrubber)

            :erlang.raise(:error, exc, __STACKTRACE__)
        catch
          kind, reason ->
            message = "Uncaught #{kind} - #{inspect(reason)}"
            stack = __STACKTRACE__
            :ok = MyTraceLight.PlugCapture.__capture_message__(message, stack)
            :erlang.raise(kind, reason, stack)
        end
      end
    end
  end

  @doc false
  def __capture_exception__(exception, stacktrace, scrubber) do
    _ =
      MyTraceLight.Callback.guard("MyTraceLight failed to capture an exception from Plug", fn ->
        MyTraceLight.capture_exception(scrub_exception(exception, scrubber),
          stacktrace: stacktrace,
          event_source: :plug,
          handled: false
        )
      end)

    :ok
  end

  @doc false
  def __capture_message__(message, stacktrace) do
    _ =
      MyTraceLight.Callback.guard("MyTraceLight failed to capture a message from Plug", fn ->
        MyTraceLight.capture_message(message, stacktrace: stacktrace, event_source: :plug)
      end)

    :ok
  end

  # `Phoenix.ActionClauseError` is the one error whose args we know the shape of -
  # a controller action is invoked as `apply(controller, action, [conn, conn.params])`.
  # We handle it explicitly: `StacktraceScrubber` does the generic per-arg scrubbing,
  # and we instruct it (via the callback) to scrub the conn through the configured
  # `:scrubber` and mirror the conn's scrubbed params onto the standalone params arg.
  defp scrub_exception(exception, scrubber) do
    if is_struct(exception, Phoenix.ActionClauseError) do
      case MyTraceLight.Callback.guard("MyTraceLight failed to scrub a Phoenix.ActionClauseError", fn ->
             MyTraceLight.Scrubber.StacktraceScrubber.scrub(
               exception,
               &scrub_action_clause_args(&1, scrubber)
             )
           end) do
        {:ok, scrubbed} -> scrubbed
        :failed -> MyTraceLight.Scrubber.StacktraceScrubber.scrub(exception)
      end
    else
      exception
    end
  end

  defp scrub_action_clause_args(args, scrubber) do
    case Enum.find(args, &is_struct(&1, Plug.Conn)) do
      nil ->
        MyTraceLight.Scrubber.StacktraceScrubber.scrub_args(args)

      conn ->
        scrubbed_conn = apply_scrubber(conn, scrubber)
        params = conn.params

        Enum.map(args, fn
          ^conn -> scrubbed_conn
          ^params -> scrubbed_conn.params
          other -> MyTraceLight.Scrubber.scrub(other)
        end)
    end
  end

  @doc false
  def default_scrubber(conn), do: MyTraceLight.Scrubber.scrub(conn)

  defp apply_scrubber(conn, scrubber) do
    invocation = MyTraceLight.Callback.to_fun(:scrubber, scrubber, [conn])

    with {:ok, scrubbed} <- MyTraceLight.Callback.run(:scrubber, invocation),
         {:ok, scrubbed} <-
           MyTraceLight.Callback.validate(
             :scrubber,
             scrubbed,
             &is_struct(&1, Plug.Conn),
             "a Plug.Conn struct"
           ) do
      scrubbed
    else
      _ -> default_scrubber(conn)
    end
  end
end
