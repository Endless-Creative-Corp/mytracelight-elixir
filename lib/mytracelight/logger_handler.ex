defmodule MyTraceLight.LoggerHandler do
  rate_limiting_options_schema = [
    max_events: [
      type: :non_neg_integer,
      required: true,
      doc: "The maximum number of events to send to MyTraceLight in the `:interval` period."
    ],
    interval: [
      type: :non_neg_integer,
      required: true,
      doc: "The interval (in *milliseconds*) to send `:max_events` events."
    ]
  ]

  options_schema = [
    level: [
      type:
        {:in,
         [:emergency, :alert, :critical, :error, :warning, :warn, :notice, :info, :debug, nil]},
      doc: false
    ],
    excluded_domains: [
      type: {:list, :atom},
      doc: false
    ],
    metadata: [
      type: {:or, [{:list, :atom}, {:in, [:all]}]},
      doc: false
    ],
    capture_level: [
      type:
        {:in,
         [:emergency, :alert, :critical, :error, :warning, :warn, :notice, :info, :debug, nil]},
      default: :error,
      type_doc: "`t:Logger.level/0`",
      doc: """
      The minimum [`Logger`
      level](https://hexdocs.pm/logger/Logger.html#module-levels) to send MyTraceLight events for.
      *Available since v13.3.0*.
      """
    ],
    capture_excluded_domains: [
      type: {:list, :atom},
      default: [:cowboy, :bandit],
      type_doc: "list of `t:atom/0`",
      doc: """
      Any messages with a domain in the configured list will not be sent as MyTraceLight events.
      The default avoids double-reporting events from `MyTraceLight.PlugCapture`.
      *Available since v13.3.0*.
      """
    ],
    capture_metadata: [
      type: {:or, [{:list, :atom}, {:in, [:all]}]},
      default: [],
      type_doc: "list of `t:atom/0`, or `:all`",
      doc: """
      Use this to include non-MyTraceLight logger metadata in captured MyTraceLight events. If it's a
      list of keys, metadata in those keys will be added in the `:extra` context (see
      `MyTraceLight.Context.set_extra_context/1`) under the `:logger_metadata` key.
      If set to `:all`, all metadata will be included. *Available since v13.3.0*.
      """
    ],
    tags_from_metadata: [
      type: {:list, :atom},
      default: [],
      doc: """
      Use this to include logger metadata as tags in reports. Metadata under the specified keys
      in those keys will be added as tags to the event. *Available since v10.9.0*.
      """
    ],
    capture_log_messages: [
      type: :boolean,
      default: false,
      doc: """
      When `true`, this module will report all logged messages to MyTraceLight (provided they're not
      filtered by `:capture_excluded_domains` and `:capture_level`). The default of `false`
      means that the handler will only send **crash reports**, which are messages with
      metadata that has the shape of an exit reason and a stacktrace.
      """
    ],
    rate_limiting: [
      type: {:or, [{:in, [nil]}, {:non_empty_keyword_list, rate_limiting_options_schema}]},
      doc: """
      *since v10.4.0* - If present, enables rate
      limiting of reported messages. This can help avoid "spamming" MyTraceLight with
      repeated log messages. To disable rate limiting, set this to `nil` or don't
      pass it altogether.

      #{NimbleOptions.docs(rate_limiting_options_schema)}
      """,
      type_doc: "`t:keyword/0` or `nil`",
      default: nil
    ],
    sync_threshold: [
      type: {:or, [nil, :non_neg_integer]},
      default: 100,
      doc: """
      (*since v10.6.0*) The number of queued events after which this handler switches
      to *sync mode*. Generally, this handler sends messages to MyTraceLight **asynchronously**,
      equivalent to using `result: :none` in `MyTraceLight.send_event/2`. However, if the number
      of queued events exceeds this threshold, the handler will switch to *sync mode*,
      where it starts using `result: :sync` to block until the event is sent. If you always
      want to use sync mode, set this option to `0`. This option effectively implements
      **overload protection**.

      If you would rather *drop events* to shed load instead, use the `:discard_threshold` option.
      `:sync_threshold` and `:discard_threshold` cannot be used together. The default behavior
      of the handler is to switch to sync mode, so to disable this option and discard events
      instead set `:sync_threshold` to `nil` and set `:discard_threshold` instead.
      """
    ],
    discard_threshold: [
      type: {:or, [nil, :non_neg_integer]},
      default: nil,
      doc: """
      (*since v10.9.0*) The number of queued events after which this handler will start
      to **discard** events. This option effectively implements **load shedding**.

      `:discard_threshold` and `:sync_threshold` cannot be used together. If you set this option,
      set `:sync_threshold` to `nil`.
      """
    ],
    logs_level: [
      type:
        {:in,
         [:emergency, :alert, :critical, :error, :warning, :warn, :notice, :info, :debug, nil]},
      default: nil,
      doc: false
    ],
    logs_excluded_domains: [
      type: {:list, :atom},
      default: [],
      doc: false
    ],
    logs_metadata: [
      type: {:or, [{:list, :atom}, {:in, [:all]}]},
      default: [],
      doc: false
    ]
  ]

  @options_schema NimbleOptions.new!(options_schema)

  @moduledoc """
  A highly-configurable [`:logger` handler](https://www.erlang.org/doc/apps/kernel/logger_chapter.html#handlers)
  that reports logged messages and crashes to MyTraceLight.

  *This module is available since v9.0.0 of this library*.

  This handler can do **two distinct things** with the messages it receives:

    * **Captured MyTraceLight events** — report crashes and (optionally) `Logger` messages such as
      `Logger.error("oops")` to MyTraceLight as events, the same way
      `MyTraceLight.capture_exception/2` and `MyTraceLight.capture_message/2` do. Crashes are always
      reported when the handler is attached; standalone messages are reported once
      `:capture_log_messages` is `true`.

    * **Structured logs** — forward log entries to [MyTraceLight's Logs
      UI](https://docs.mytracelight.my.id/develop/sdk/telemetry/logs/) as structured log events. This is
      active once a logs level is set — `:level` under the `:logs` option of your MyTraceLight
      configuration, which a hand-attached handler can override with `:logs_level`.

  The two are independent: a single log can become a captured MyTraceLight event, a structured
  log, both, or neither, depending on configuration.

  > #### You usually don't add this handler manually {: .tip}
  >
  > Setting the `:logs` option makes the SDK **automatically attach** this handler at
  > startup — you do **not** need to call `:logger.add_handler/3` or
  > `Logger.add_handlers/1` yourself. Configure it through that same `:logs` option (see the
  > [MyTraceLight configuration](MyTraceLight.html#module-configuration) and the
  > ["Sending logs to MyTraceLight"](#module-sending-logs-to-mytracelight) section below). Add the
  > handler manually only when you want full control over the options documented under
  > ["Configuration"](#module-configuration).

  > #### When to Use the Handler vs the Backend? {: .info}
  >
  > MyTraceLight's Elixir SDK also ships with `MyTraceLight.LoggerBackend`, an Elixir `Logger`
  > backend. The backend has similar functionality to this handler. The main functional
  > difference is that `MyTraceLight.LoggerBackend` runs in its own process, while
  > `MyTraceLight.LoggerHandler` runs in the process that logs. The latter is generally
  > preferable.
  >
  > The reason both exist is that `:logger` handlers are a relatively-new
  > feature in Erlang/OTP, and `MyTraceLight.LoggerBackend` was created before `:logger`
  > handlers were introduced.
  >
  > In general, use `MyTraceLight.LoggerHandler` whenever possible. In future Elixir releases,
  > `Logger` backends may become deprecated and hence `MyTraceLight.LoggerBackend` may be
  > eventually removed.

  ## Features

  This logger handler provides the features listed here.

  ### Crash Reports

  The reason you'll want to add this handler to your application is so that you can
  report **crashes** in your system to MyTraceLight. Sometimes, you're able to catch exceptions
  and handle them (such as reporting them to MyTraceLight), which is what you can do with
  `MyTraceLight.PlugCapture` for example.

  However, Erlang/OTP systems are made of processes running concurrently, and
  sometimes those processes **crash and exit**. If you're not explicitly catching
  exceptions in those processes to report them to MyTraceLight, then you won't see those
  crash reports in MyTraceLight. That's where this handler comes in. This handler hooks
  into `:logger` and reports nicely-formatted crash reports to MyTraceLight.

  ### Overload Protection

  This handler has built-in *overload protection* via the `:sync_threshold`
  configuration option. Under normal circumstances, this handler sends events to
  MyTraceLight asynchronously, without blocking the logging process. However, if the
  number of queued up events exceeds the `:sync_threshold`, then this handler
  starts *blocking* the logging process until the event is sent.

  *Overload protection is available since v10.6.0*.

  ### Rate Limiting

  You can configure this handler to rate-limit the number of messages it sends to
  MyTraceLight. This can help avoid "spamming" MyTraceLight. See the `:rate_limiting` configuration
  option.

  *Rate limiting is available since v10.5.0*.

  ## Usage

  To add this handler to your system, see [the documentation for handlers in
  Elixir](https://hexdocs.pm/logger/Logger.html#module-erlang-otp-handlers).

  You can configure this handler in the `:logger` key under your application's configuration,
  potentially alongside other `:logger` handlers:

      config :my_app, :logger, [
        {:handler, :my_mytracelight_handler, MyTraceLight.LoggerHandler, %{
          config: %{capture_metadata: [:file, :line]}
        }}
      ]

  If you do this, then you'll want to add this to your application's `c:Application.start/2`
  callback, similarly to what you would do with `MyTraceLight.LoggerBackend` and the
  call to `Logger.add_backend/1`:

      def start(_type, _args) do
        Logger.add_handlers(:my_app)

        # ...
      end

  Alternatively, you can *skip the `:logger` configuration* and add the handler directly
  to your application's `c:Application.start/2` callback:

      def start(_type, _args) do
        :logger.add_handler(:my_mytracelight_handler, MyTraceLight.LoggerHandler, %{
          config: %{capture_metadata: [:file, :line]}
        })

        # ...
      end

  ## Sending logs to MyTraceLight

  To send structured logs to [MyTraceLight's logs
  feature](https://docs.mytracelight.my.id/develop/sdk/telemetry/logs/), set `:level` under the `:logs`
  option in your MyTraceLight configuration. That auto-attaches the handler — there is **no need**
  to configure `:logger` or call `:logger.add_handler/3`:

      config :mytracelight,
        # ...
        logs: [level: :info, metadata: [:request_id]]

  With this configuration, every `Logger` call at `:info` or above becomes a structured log
  event in MyTraceLight, and crashes are still reported as captured MyTraceLight events (just like the manual
  setup above). The `:logs` options are documented in the
  [MyTraceLight configuration](MyTraceLight.html#module-configuration).

  ### Also capturing `Logger` messages as MyTraceLight events

  By default the auto-attached handler reports **crashes** as MyTraceLight events but leaves
  standalone messages (such as `Logger.error("oops")`) alone. To also report those messages
  as MyTraceLight events — for example, to turn `Logger.error/1` calls into MyTraceLight issues while
  keeping `Logger.info/1` out of your issues stream — set `:capture_log_messages` to `true`
  and tune the other `:capture_*` keys under `:logs`:

      config :mytracelight,
        logs: [
          level: :info,                          # structured logs at :info and above
          capture_log_messages: true,            # also report messages as MyTraceLight events...
          capture_level: :error,                 # ...but only at :error and above
          capture_metadata: :all,                # include Logger metadata in those events
          capture_excluded_domains: [:cowboy]    # domains to exclude from those events
        ]

  The `:capture_*` keys configure captured MyTraceLight events and are independent from the
  matching logs feature keys (`:metadata`/`:capture_metadata`,
  `:excluded_domains`/`:capture_excluded_domains`).

  > #### Including `Logger` metadata {: .info}
  >
  > For the auto-attached handler, metadata for the two destinations is configured
  > separately. The `:metadata` key **under `:logs`** lists the `Logger` metadata attached
  > as attributes on **structured logs**. The `:capture_metadata`
  > key lists the metadata attached under `:extra` (as `logger_metadata`) on captured
  > MyTraceLight events. Both accept a list of keys or `:all`, and both default to `[]`. So if your
  > custom metadata is missing from a captured event, set
  > `config :mytracelight, logs: [capture_metadata: [...]]` (or `:all`). When you add the handler
  > manually instead, use this module's own `:capture_metadata`
  > [configuration option](#module-configuration).

  ## Configuration

  This handler supports the following configuration options:

  #{NimbleOptions.docs(@options_schema)}

  The previous handler option names `:level`, `:excluded_domains`, and `:metadata` are
  still accepted as aliases for `:capture_level`, `:capture_excluded_domains`, and
  `:capture_metadata`, respectively.

  ## Examples

  To log all messages with level `:error` and above to MyTraceLight, set `:capture_log_messages`
  to `true`:

      config :my_app, :logger, [
        {:handler, :my_mytracelight_handler, MyTraceLight.LoggerHandler, %{
          config: %{
            capture_metadata: [:file, :line],
            capture_log_messages: true,
            capture_level: :error
          }
        }}
      ]

  Now, logs like this will be reported as messages to MyTraceLight:

      Logger.error("Something went wrong")

  If you want to customize options for the reported message, use the `:mytracelight` metadata
  key in the `Logger` call. For example, to add a tag to the MyTraceLight event:

      Logger.error("Something went wrong", mytracelight: [tags: %{my_tag: "my_value"}])

  MyTraceLight context (in `:mytracelight`) is also read from the logger metadata, so you can configure
  it for a whole process (with `Logger.metadata/1`). Last but not least, context is also read
  from the ancestor chain of the process (`:"$callers"`), so if you set `:mytracelight` context
  in a process and then spawn something like a task or a GenServer from that process,
  the context will be included in the reported messages.
  """

  @moduledoc since: "9.0.0"

  alias MyTraceLight.Config
  alias MyTraceLight.LoggerHandler.{ErrorBackend, LogsBackend, RateLimiter}

  # The config for this logger handler.
  #
  # The `:capture_*` fields configure captured MyTraceLight events. The `:logs_*` fields
  # configure structured logs for the auto-attached handler.
  defstruct [
    :capture_level,
    :capture_excluded_domains,
    :capture_metadata,
    :tags_from_metadata,
    :capture_log_messages,
    :rate_limiting,
    :sync_threshold,
    :discard_threshold,
    :logs_level,
    :logs_excluded_domains,
    :logs_metadata,
    backends: []
  ]

  ## Logger handler callbacks

  # Callback for :logger handlers
  @doc false
  @spec adding_handler(:logger.handler_config()) :: {:ok, :logger.handler_config()}
  def adding_handler(config) do
    # The :config key may not be here.
    mytracelight_config = Map.get(config, :config, %{})

    handler_config = %__MODULE__{} |> cast_config(mytracelight_config) |> put_backends()

    config = Map.put(config, :config, handler_config)

    result =
      if rate_limiting_config = config.config.rate_limiting do
        _ = RateLimiter.start_under_mytracelight_supervisor(config.id, rate_limiting_config)
        {:ok, config}
      else
        {:ok, config}
      end

    # If a user explicitly registers their own MyTraceLight.LoggerHandler (i.e., not the
    # auto-registered :mytracelight_log_handler), remove the auto-registered one to prevent
    # duplicate log capture. We do this after all validation so that if config is
    # invalid (and adding_handler raises), the auto-handler stays active. We spawn a
    # separate process because adding_handler/1 is called from within the logger
    # gen_server process, and calling :logger.remove_handler/1 directly would deadlock.
    if config.id != :mytracelight_log_handler do
      _ = spawn(fn -> :logger.remove_handler(:mytracelight_log_handler) end)
      :ok
    end

    result
  end

  # Callback for :logger handlers
  @doc false
  @spec changing_config(:update, :logger.handler_config(), :logger.handler_config()) ::
          {:ok, :logger.handler_config()}
  def changing_config(:update, old_config, new_config) do
    new_mytracelight_config =
      if is_struct(new_config.config, __MODULE__) do
        # Drop the internally-managed fields that are not part of the user-facing
        # options schema so they don't trip NimbleOptions validation.
        new_config.config
        |> Map.from_struct()
        |> Map.drop([:backends])
      else
        new_config.config
      end

    updated_config =
      update_in(old_config, [:config], &(&1 |> cast_config(new_mytracelight_config) |> put_backends()))

    _ignored =
      cond do
        updated_config.config.rate_limiting == old_config.config.rate_limiting ->
          :ok

        # Turn off rate limiting.
        old_config.config.rate_limiting && is_nil(updated_config.config.rate_limiting) ->
          :ok = RateLimiter.terminate_and_delete(updated_config.id)

        # Turn on rate limiting.
        is_nil(old_config.config.rate_limiting) && updated_config.config.rate_limiting ->
          RateLimiter.start_under_mytracelight_supervisor(
            updated_config.id,
            updated_config.config.rate_limiting
          )

        # The config changed, so restart the rate limiter with the new config.
        true ->
          :ok = RateLimiter.terminate_and_delete(updated_config.id)

          RateLimiter.start_under_mytracelight_supervisor(
            updated_config.id,
            updated_config.config.rate_limiting
          )
      end

    {:ok, updated_config}
  end

  # Callback for :logger handlers
  @doc false
  def removing_handler(%{id: id}) do
    :ok = RateLimiter.terminate_and_delete(id)
  end

  # Callback for :logger handlers
  @doc false
  @spec log(:logger.log_event(), :logger.handler_config()) :: :ok
  def log(log_event, %{config: %__MODULE__{backends: backends} = config, id: handler_id}) do
    # Dispatch to all configured backends.
    # Rescue any exceptions to prevent OTP from removing the handler entirely
    # when a single event fails to process.
    Enum.each(backends, fn backend ->
      try do
        backend.handle_event(log_event, config, handler_id)
      rescue
        _ -> :ok
      end
    end)

    :ok
  end

  ## Helpers

  defp cast_config(%__MODULE__{} = existing_config, new_config)
       when is_map(new_config) or is_list(new_config) do
    validated_config =
      new_config
      |> config_to_list()
      |> normalize_aliases()
      |> NimbleOptions.validate!(@options_schema)

    config = struct!(existing_config, canonical_config(validated_config))

    if config.sync_threshold && config.discard_threshold do
      raise ArgumentError,
            ":sync_threshold and :discard_threshold cannot be used together, one of them must be nil"
    else
      config
    end
  end

  defp config_to_list(config) when is_map(config), do: Map.to_list(config)
  defp config_to_list(config) when is_list(config), do: config

  defp normalize_aliases(config) do
    config
    |> maybe_put_alias(:level, :capture_level)
    |> maybe_put_alias(:excluded_domains, :capture_excluded_domains)
    |> maybe_put_alias(:metadata, :capture_metadata)
  end

  defp maybe_put_alias(config, alias_key, canonical_key) do
    cond do
      Keyword.has_key?(config, canonical_key) ->
        config

      Keyword.has_key?(config, alias_key) ->
        Keyword.put(config, canonical_key, Keyword.fetch!(config, alias_key))

      true ->
        config
    end
  end

  defp canonical_config(validated_config) do
    validated_config
    |> Keyword.drop([:level, :excluded_domains, :metadata])
  end

  # Structured logs are enabled by the presence of a logs level, which a handler attached
  # by hand inherits from the global config when it doesn't set one of its own. The
  # effective level is resolved here, at setup time, so the backend never reads the config
  # on the logging hot path. ErrorBackend is always present: it reports crashes, and
  # standalone messages once :capture_log_messages is on.
  defp put_backends(%__MODULE__{} = config) do
    case config.logs_level || global_logs_level() do
      nil -> %{config | backends: [ErrorBackend]}
      level -> %{config | logs_level: level, backends: [ErrorBackend, LogsBackend]}
    end
  end

  defp global_logs_level do
    case Config.logs() do
      nil -> nil
      logs -> Keyword.get(logs, :level)
    end
  end
end
