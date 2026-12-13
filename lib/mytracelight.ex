defmodule MyTraceLight do
  @moduledoc """
  Provides the functionality to submit events to [MyTraceLight](https://mytracelight.my.id).

  This library can be used to submit events to MyTraceLight from any Elixir application.
  It supports several ways of reporting events:

    * Manually — see `capture_exception/2` and `capture_message/2`.

    * Through an [Erlang `:logger`](https://www.erlang.org/doc/apps/kernel/logger.html) handler —
      see `MyTraceLight.LoggerHandler`.

    * Through an Elixir `Logger` backend — see `MyTraceLight.LoggerBackend`.

    * Automatically for Plug/Phoenix applications — see the
      [*Setup with Plug and Phoenix* guide](setup-with-plug-and-phoenix.html), and the
      `MyTraceLight.PlugCapture` and `MyTraceLight.PlugContext` modules.

    * Through integrations for various ecosystem tools, like [Oban](oban-integration.html)
      or [Quantum](quantum-integration.html).

  ## Usage

  Add the following to your production configuration:

      # In config/prod.exs
      config :mytracelight, dsn: "https://public:secret@app.mytracelight.my.id/1",
        environment_name: :prod,
        tags: %{
          env: "production"
        }

  MyTraceLight uses the `:dsn` option to determine whether it should record exceptions. If
  `:dsn` is set, then MyTraceLight records exceptions. If it's not set or set to `nil`,
  then simply no events are sent to MyTraceLight.

  > #### Included Environments {: .warning}
  >
  > Before v10.0.0, the recommended way to control whether to report events to MyTraceLight
  > was the `:included_environments` option (a list of environments to report events for).
  > This was used together with the `:environment_name` option to determine whether to
  > send events. `:included_environments` is deprecated in v10.0.0 in favor of setting
  > or not setting `:dsn`. It will be removed in v12.0.0.

  You can even rely on more specific logic to determine the environment name. It's
  not uncommon for most applications to have a "staging" environment. In order
  to handle this without adding an additional Mix environment, you can set an
  environment variable that determines the release level. By default, MyTraceLight
  picks up the `MYTRACELIGHT_ENVIRONMENT` variable (*at runtime, when starting*).
  Otherwise, you can read the variable at runtime. Do this only in
  `config/runtime.exs` so that it will work both for local development as well
  as Mix releases.

      # In config/runtime.exs
      if config_env() == :prod do
        config :mytracelight, dsn: "https://public:secret@app.mytracelight.my.id/1",
          environment_name: System.fetch_env!("RELEASE_LEVEL")
      end

  In this example, we are getting the environment name from the `RELEASE_LEVEL`
  environment variable. Now, on our servers, we can set the environment variable
  appropriately. The `config_env() == :prod` check ensures that we only set
  `:dsn` in production, effectively only enabling reporting in production-like
  environments.

  MyTraceLight supports many configuration options. See the [*Configuration*
  section](#module-configuration) for complete documentation.

  ## Configuration

  *See also the [official MyTraceLight
  documentation](https://docs.mytracelight.my.id/platforms/elixir/configuration/).*

  You can configure MyTraceLight through the application environment, under the `:mytracelight` application.
  For example, you can do this in `config/config.exs`:

      # config/config.exs
      config :mytracelight,
        # ...

  **MyTraceLight reads the configuration when the `:mytracelight` application starts**, and
  will not pick up any changes after that. This is in line with how other
  MyTraceLight SDKs (and many other Erlang/Elixir libraries) work. The reason
  for this choice is performance: the SDK performs validation on application
  start and then caches the configuration (in [`:persistent_term`](`:persistent_term`)).

  > #### Updating Configuration at Runtime {: .tip}
  >
  > If you *must* update configuration at runtime, use `put_config/2`. This
  > function is not efficient (since it updates terms in `:persistent_term`),
  > but it works in a pinch. For example, it's useful if you're verifying
  > that you send the right events to MyTraceLight in your test suite, so you need to
  > change the `:dsn` configuration to point to a local server that you can verify
  > requests on.

  Below you can find all the available configuration options.

  #{MyTraceLight.Config.docs()}

  > #### Configuration Through System Environment {: .info}
  >
  > MyTraceLight supports loading some configuration from the system environment.
  > The supported environment variables are: `MYTRACELIGHT_RELEASE`, `MYTRACELIGHT_ENVIRONMENT`,
  > and `MYTRACELIGHT_DSN`. See the `:release`, `:environment_name`, and `:dsn` configuration
  > options respectively for more information.

  ## Filtering Exceptions

  If you would like to prevent MyTraceLight from sending certain exceptions, you can
  use the `:before_send` configuration option. See the [*Event Callbacks*
  section](#module-event-callbacks) below.

  Before v9.0.0, the recommended way to filter out exceptions was to use a *filter*,
  that is, a module implementing the `MyTraceLight.EventFilter` behaviour. This is still supported,
  but is now deprecated. See `MyTraceLight.EventFilter` for more information.

  If the configured filter cannot be called, or its `c:MyTraceLight.EventFilter.exclude_exception?/2`
  callback crashes, the exception is excluded and the failure is logged. See the
  [*Crashing Callbacks* section](#module-crashing-callbacks) below.

  ## Event Callbacks

  You can configure the `:before_send` and `:after_send_event` options to
  customize what happens before and/or after sending an event. The `:before_send`
  callback must be of type `t:before_send_event_callback/0` and the `:after_send_event`
  callback must be of type `t:after_send_event_callback/0`. For example, you
  can set:

      config :mytracelight,
        before_send: {MyModule, :before_send},
        after_send_event: {MyModule, :after_send}

  `MyModule` could look like this:

      defmodule MyModule do
        @spec before_send(MyTraceLight.Event.t()) :: MyTraceLight.Event.t()
        def before_send(event) do
          metadata = Map.new(Logger.metadata())
          %MyTraceLight.Event{event | extra: Map.merge(event.extra, metadata)}
        end

        @spec after_send(MyTraceLight.Event.t(), {:ok, String.t()} | {:error, any()}) :: any()
        def after_send(event, result) do
          case result do
            {:ok, id} ->
              Logger.info("Successfully sent event!")

            {:error, _reason} ->
              Logger.info(fn -> "Did not successfully send event! \#{inspect(event)}" end)
          end
        end
      end

  If the `before_send` callback returns `nil` or `false`, the event is not reported.

  ## Crashing Callbacks

  *Available since 14.0.0.*

  When a callback you configure raises, throws, or exits, MyTraceLight catches the failure and logs
  it at the `:error` level instead of letting it reach the code that was reporting the event
  or serving the request. The log carries the `:mytracelight` logger domain, so the SDK never
  reports its own callback failure as an event.

  What happens next depends on where the callback runs.

  ### Event Callbacks

  If a `:before_send`, `:after_send_event`, `:filter`, `:before_send_log`,
  `:before_send_metric`, or `:traces_sampler` callback fails, the item being handled is
  dropped:

    * A `:before_send` callback that crashes is treated like one that returned `false`.
      The event or transaction is not sent, and the capture function returns `:excluded`.

    * A `:filter` module that cannot be called, or whose
      `c:MyTraceLight.EventFilter.exclude_exception?/2` crashes, is treated like one that
      excluded the exception. `capture_exception/2` returns `:excluded`.

    * A `:before_send_log` or `:before_send_metric` callback that crashes is treated like one
      that returned `nil`. The log event or metric is not sent, and the rest of the batch it
      belongs to is unaffected.

  An `:after_send_event` callback runs once the event has already been sent and its
  return value is ignored, so a crash there changes nothing the caller sees: the send
  result is still the one the transport produced.

  A `:traces_sampler` callback that crashes does not drop the trace outright. Sampling
  falls back to the configured `:traces_sample_rate`, so the trace is kept or dropped at
  the rate you configured. If `:traces_sample_rate` is not configured either, the trace is
  dropped and the child spans of that trace inherit that decision instead of calling the
  failing sampler again.

  ### Request Callbacks

  The callbacks that `MyTraceLight.PlugContext`, `MyTraceLight.PlugCapture`, and `MyTraceLight.LiveViewHook`
  accept run inside your request or LiveView process, where a failure of theirs would break
  your application rather than just the report. It cannot: the request is served, and the
  LiveView keeps running, exactly as they would have without MyTraceLight. `MyTraceLight.PlugCapture`
  additionally re-raises your application's original exception unchanged, whatever fails
  while it is capturing it.

  Nothing is dropped either. The event is still reported, and only the field the failing
  callback was responsible for degrades:

  | Callback | Value reported after a crash |
  | --- | --- |
  | `MyTraceLight.PlugContext`'s `:body_scrubber`, `:header_scrubber`, `:cookie_scrubber`, or `:url_scrubber` | the SDK's own default scrubber for that field |
  | `MyTraceLight.PlugContext`'s `:remote_address_reader` | the address the SDK's default reader produces |
  | `MyTraceLight.PlugCapture`'s `:scrubber` | the connection scrubbed by `MyTraceLight.Scrubber.scrub/1` |
  | `MyTraceLight.LiveViewHook`'s `:scrubber` | redacted breadcrumb data, that is, an empty map |

  > #### A crashed scrubber reports more, not less {: .warning}
  >
  > Apart from `MyTraceLight.LiveViewHook`, which redacts the data outright, falling back to the
  > SDK's default scrubber means that data only your custom scrubber was dropping is sent to
  > MyTraceLight for as long as that scrubber keeps failing. The error-level log is the only signal,
  > so alert on it rather than treating a custom scrubber as a guarantee.

  ### Oban Callbacks

  The callbacks the Oban integration accepts run inside `:telemetry` handlers, and
  `:telemetry` permanently detaches a handler that fails. MyTraceLight's two Oban handlers
  therefore catch every failure in their own body, so a callback of yours that keeps failing
  never stops later jobs from being reported or checked in.

  No Oban item is dropped because one of these callbacks failed. The two that only return a
  decision fail open, and the three that customize an item fall back to what the SDK derived
  on its own:

  | Callback | Behavior after a crash |
  | --- | --- |
  | `:should_report_error_callback` | the job error is reported |
  | `:should_report_error_check_in_callback` | the failed check-in is reported |
  | `:oban_tags_to_mytracelight_tags` | the event carries the SDK's own Oban tags (`oban_worker`, `oban_queue`, and `oban_state`) and none of yours |
  | `:monitor_slug_generator` | the check-in uses the slug derived from the worker name |
  | `c:MyTraceLight.Integrations.Oban.Cron.mytracelight_check_in_configuration/1` | the check-in uses the slug and monitor config the integration inferred, with nothing merged in |

  > #### A crashing check-in customization sends the check-in elsewhere {: .warning}
  >
  > A check-in whose `:monitor_slug_generator` or `mytracelight_check_in_configuration/1` failed is
  > still sent, but under the SDK's default slug rather than the one you configured. For as
  > long as the callback keeps failing, the monitor you meant to check in to receives nothing
  > and looks idle, while a monitor under the default slug receives the check-ins instead. The
  > error-level log is the only signal.

  If a failure happens elsewhere in one of the handlers, the check-in or error event it was
  about to send is lost. That loss is counted in client reports under `internal_sdk_error`
  rather than passing silently.

  ## Reporting Source Code

  MyTraceLight supports reporting the source code of (and around) the line that
  caused an issue. An example configuration to enable this functionality is:

      config :mytracelight,
        dsn: "https://public:secret@app.mytracelight.my.id/1",
        enable_source_code_context: true,
        root_source_code_paths: [File.cwd!()],
        context_lines: 5

  To support this functionality, MyTraceLight needs to **package** source code
  and store it so that it's available in the compiled application. Packaging source
  code is an active step you have to take; use the [`mix
  mytracelight.package_source_code`](`Mix.Tasks.Mytracelight.PackageSourceCode`) Mix task to do that.

  MyTraceLight stores the packaged source code in its `priv` directory. This is included by
  default in [Mix releases](`Mix.Tasks.Release`). Once the source code is packaged
  and ready to ship with your release, MyTraceLight will load it when the `:mytracelight` application
  starts. If there are issues with loading the packaged code, MyTraceLight will log some warnings
  but will boot up normally and it just won't report source code context.

  > #### Prune Large File Trees {: .tip}
  >
  > Due to MyTraceLight reading the file system and defaulting to a recursive search
  > of directories, it is important to check your configuration and compilation
  > environment to avoid a folder recursion issue. You might see problems when
  > deploying to the root folder, so it is best to follow the practice of
  > compiling your application in its own folder. Modifying the
  > `:source_code_path_pattern` configuration option from its default is also
  > an avenue to avoid compile problems, as well as pruning unnecessary files
  > with `:source_code_exclude_patterns`.
  """

  alias MyTraceLight.{
    Callback,
    CheckIn,
    Client,
    ClientError,
    ClientReport,
    Config,
    Event,
    LoggerUtils,
    Options,
    TelemetryProcessor
  }

  @typedoc """
  A callback to use with the `:before_send` configuration option.
  configuration options.k

  If this is `{module, function_name}`, then `module.function_name(event)` will
  be called, where `event` is of type `t:MyTraceLight.Event.t/0`.

  See the [*Configuration* section](#module-configuration) in the module documentation
  for more information on configuration.
  """
  @typedoc since: "9.0.0"
  @type before_send_event_callback() ::
          (MyTraceLight.Event.t() -> as_boolean(MyTraceLight.Event.t()))
          | {module(), function_name :: atom()}

  @typedoc """
  A callback to use with the `:after_send_event` configuration option.

  If this is `{module, function_name}`, then `module.function_name(event, result)` will
  be called, where `event` is of type `t:MyTraceLight.Event.t/0`.
  """
  @typedoc since: "9.0.0"
  @type after_send_event_callback() ::
          (MyTraceLight.Event.t(), result :: term() -> term())
          | {module(), function_name :: atom()}

  @typedoc """
  A callback to use with the `:before_send_log` configuration option.

  If this is `{module, function_name}`, then `module.function_name(log_event)` will
  be called, where `log_event` is of type `t:MyTraceLight.LogEvent.t/0`.
  """
  @typedoc since: "12.0.0"
  @type before_send_log_callback() ::
          (MyTraceLight.LogEvent.t() -> as_boolean(MyTraceLight.LogEvent.t()))
          | {module(), function_name :: atom()}

  @typedoc """
  A callback to use with the `:before_send_metric` configuration option.

  If this is `{module, function_name}`, then `module.function_name(metric)` will
  be called, where `metric` is of type `t:MyTraceLight.Metric.t/0`.
  """
  @typedoc since: "13.0.0"
  @type before_send_metric_callback() ::
          (MyTraceLight.Metric.t() -> as_boolean(MyTraceLight.Metric.t()))
          | {module(), function_name :: atom()}

  @typedoc """
  The strategy to use when sending an event to MyTraceLight.
  """
  @typedoc since: "9.0.0"
  @type send_type() :: :sync | :none

  @type send_result() ::
          {:ok, event_or_envelope_id :: String.t()}
          | {:error, ClientError.t()}
          | :ignored
          | :unsampled
          | :excluded

  @doc """
  Parses and submits an exception to MyTraceLight.

  This only sends the exception if the `:dsn` configuration option is set
  and is not `nil`. See the [*Configuration* section](#module-configuration)
  in the module documentation.

  ## Options

  #{Options.docs_for(:capture_exception)}
  """
  @spec capture_exception(Exception.t(), keyword()) :: send_result()
  def capture_exception(exception, options \\ []) do
    filter_module = Config.filter()
    event_source = Keyword.get(options, :event_source)
    {send_opts, create_event_opts} = Options.split_send_event_options(options)

    exclude? =
      Callback.run(
        :filter,
        fn -> filter_module.exclude_exception?(exception, event_source) end,
        true,
        discard: {:callback_error, "error"}
      )

    if exclude? do
      :excluded
    else
      exception
      |> Event.transform_exception(create_event_opts)
      |> send_event(send_opts)
    end
  end

  @doc """
  Puts the last event ID sent to the server for the current process in
  the process dictionary.
  """
  @spec put_last_event_id_and_source(String.t()) :: {String.t(), atom() | nil} | nil
  def put_last_event_id_and_source(event_id, source \\ nil) when is_binary(event_id) do
    Process.put(:mytracelight_last_event_id_and_source, {event_id, source})
  end

  @doc """
  Gets the last event ID sent to the server from the process dictionary.
  Since it uses the process dictionary, it will only return the last event
  ID sent within the current process.
  """
  @spec get_last_event_id_and_source() :: {String.t(), atom() | nil} | nil
  def get_last_event_id_and_source do
    Process.get(:mytracelight_last_event_id_and_source)
  end

  @doc """
  Reports a message to MyTraceLight.

  ## Options

  #{Options.docs_for(:capture_message)}

  ## Interpolation (since v10.1.0)

  The `message` argument supports interpolation. You can pass a string with formatting
  markers as `%s`, and then pass in the `:interpolation_parameters` option as a list
  of positional parameters to interpolate. For example:

      MyTraceLight.capture_message("Error with user %s", interpolation_parameters: ["John"])

  This way, MyTraceLight will group the messages based on the non-interpolated string, but it
  will show the interpolated string in the UI.

  > #### Missing or Extra Parameters {: .neutral}
  >
  > If the message string has more `%s` markers than parameters, the extra `%s` markers
  > are included as is and the SDK doesn't raise any error. If you pass in more interpolation
  > parameters than `%s` markers, the extra parameters are ignored as well. This is because
  > the SDK doesn't want to be the cause of even more errors in your application when what
  > you're trying to do is report an error in the first place.
  """
  @spec capture_message(String.t(), keyword()) :: send_result
  def capture_message(message, opts \\ []) when is_binary(message) do
    {send_opts, create_event_opts} =
      opts
      |> Keyword.put(:message, message)
      |> Options.split_send_event_options()

    event = Event.create_event(create_event_opts)
    send_event(event, send_opts)
  end

  @doc """
  Sends an event to MyTraceLight.

  An **event** is the most generic payload you can send to MyTraceLight. It encapsulates
  information about an exception, a message, or any other event that you want to
  report. To manually build events, see the functions in `MyTraceLight.Event`.

  This function doesn't build the event for you, it only *sends* it. Most of the time,
  you'll want to use `capture_exception/2` or `capture_message/2`. To manually create events,
  see `MyTraceLight.Event.create_event/1`.

  ## Options

  #{Options.docs_for(:send_event)}

  > #### Async Send {: .error}
  >
  > Before v9.0.0 of this library, the `:result` option also supported the `:async` value.
  > This would spawn a `Task` to make the API call, and would return a `{:ok, Task.t()}` tuple.
  > You could use `Task` operations to wait for the result asynchronously. Since v9.0.0, this
  > option is not present anymore. Instead, you can spawn a task yourself that then calls this
  > function with `result: :sync`. The effect is exactly the same.

  > #### Sending Exceptions and Messages {: .tip}
  >
  > This function is **low-level**, and mostly intended for library developers,
  > or folks that want to have full control on what they report to MyTraceLight. For most
  > use cases, use `capture_exception/2` or `capture_message/2`.
  """
  @spec send_event(Event.t(), keyword()) :: send_result
  def send_event(event, options \\ []) do
    # TODO: remove on v12.0.0, :included_environments was deprecated in 10.0.0.
    included_envs = Config.included_environments()

    cond do
      is_nil(event.message) and event.exception == [] ->
        LoggerUtils.log("Cannot report event without message or exception: #{inspect(event)}")
        ClientReport.Sender.record_discarded_events(:event_processor, [event])
        :ignored

      included_envs == :all or to_string(Config.environment_name()) in included_envs ->
        Client.send_event(event, options)

      true ->
        :ignored
    end
  end

  def send_transaction(transaction, options \\ []) do
    # TODO: remove on v12.0.0, :included_environments was deprecated in 10.0.0.
    included_envs = Config.included_environments()

    cond do
      included_envs == :all or to_string(Config.environment_name()) in included_envs ->
        Client.send_transaction(transaction, options)

      true ->
        :ignored
    end
  end

  @doc """
  Captures a check-in built with the given `options`.

  Check-ins are used to report the status of a monitor to MyTraceLight. This is used
  to track the health and progress of **cron jobs**. This function is somewhat
  low level, and mostly useful when you want to report the status of a cron
  but you are not using any common library to manage your cron jobs.

  This function buffers the check-in through the telemetry processor and returns
  right away with `{:ok, check_in_id}`, where `check_in_id` is the ID of the
  check-in. You can use this ID to send updates about the same check-in. Use
  `flush/1` if you need to block until buffered telemetry has been sent.

  This requires `:check_in` to be listed in the `:telemetry_processor_categories`
  configuration, which is the default. Without it, the check-in is sent with a
  *synchronous* HTTP request instead, which returns `{:error, reason}` if it fails.

  > #### Setting the DSN {: .warning}
  >
  > If the `:dsn` configuration is not set, this function won't report the check-in
  > to MyTraceLight and will instead return `:ignored`. This behaviour is consistent with
  > the rest of the SDK (such as `capture_exception/2`).

  ## Examples

  Say you have a GenServer which periodically sends a message to itself to execute some
  job. You could monitor the health of this GenServer by reporting a check-in to MyTraceLight.

  For example:

      @impl GenServer
      def handle_info(:execute_periodic_job, state) do
        # Report that the job started.
        {:ok, check_in_id} = MyTraceLight.capture_check_in(status: :in_progress, monitor_slug: "genserver-job")

        :ok = do_job(state)

        # Report that the job ended successfully.
        MyTraceLight.capture_check_in(check_in_id: check_in_id, status: :ok, monitor_slug: "genserver-job")

        {:noreply, state}
      end

  """
  @doc since: "10.2.0"
  @spec capture_check_in(keyword()) ::
          {:ok, check_in_id :: String.t()} | :ignored | {:error, ClientError.t()}
  def capture_check_in(options) when is_list(options) do
    options
    |> CheckIn.new()
    |> Client.send_check_in(options)
  end

  @doc ~S"""
  Updates the value of `key` in the configuration *at runtime*.

  Once the `:mytracelight` application starts, it validates and caches the value of the
  configuration options you start it with. Because of this, updating configuration
  at runtime requires this function as opposed to just changing the application
  environment.

  > #### This Function Is Slow {: .warning}
  >
  > This function updates terms in [`:persistent_term`](`:persistent_term`), which is what
  > this SDK uses to cache configuration. Updating terms in `:persistent_term` is slow
  > and can trigger full GC sweeps. We recommend only using this function in rare cases,
  > or during tests.

  ## Examples

  For example, if you're using [`Bypass`](https://github.com/PSPDFKit-labs/bypass) to test
  that you send the correct events to MyTraceLight:

      test "reports the correct event to MyTraceLight" do
        bypass = Bypass.open()

        Bypass.expect(...)

        MyTraceLight.put_config(:dsn, "http://public:secret@localhost:#{bypass.port}/1")
        MyTraceLight.put_config(:send_result, :sync)

        my_function_to_test()
      end

  """
  @doc since: "10.0.0"
  @spec put_config(atom(), term()) :: :ok
  defdelegate put_config(key, value), to: Config

  @doc """
  Returns the currently-set MyTraceLight DSN, *if set* (or `nil` otherwise).

  This is useful in situations like capturing user feedback.
  """
  @doc since: "10.6.0"
  @spec get_dsn() :: String.t() | nil
  def get_dsn do
    case Config.dsn() do
      %MyTraceLight.DSN{original_dsn: original_dsn} -> original_dsn
      nil -> nil
    end
  end

  @doc """
  Flushes all pending events to MyTraceLight.

  This is a blocking call that drains all the buffers and waits for the scheduler
  to process all pending items. The SDK automatically calls this with the default
  timeout before stopping its supervision tree during graceful application shutdown.

  Call it explicitly when you need to flush earlier or use a different timeout.

  ## Options

    * `:timeout` - Maximum time to wait for flush to complete (default: 5000ms)

  ## Examples

      # Flush with default timeout
      MyTraceLight.flush()

      # Flush with custom timeout
      MyTraceLight.flush(timeout: 10_000)

  """
  @doc since: "12.0.0"
  @spec flush(keyword()) :: :ok
  def flush(opts \\ []) do
    timeout = Keyword.get(opts, :timeout, 5000)

    try do
      TelemetryProcessor.flush(TelemetryProcessor.default_name(), timeout)
    catch
      :exit, {:noproc, _} ->
        LoggerUtils.warning("MyTraceLight.flush/1 failed: TelemetryProcessor not running")
        :ok

      :exit, reason ->
        LoggerUtils.warning("MyTraceLight.flush/1 failed unexpectedly: #{inspect(reason)}")
        :ok
    end
  end
end
