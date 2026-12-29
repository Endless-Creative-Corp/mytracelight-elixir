<p align="center">
  <a href="https://mytracelight.my.id/?utm_source=github&utm_medium=logo" target="_blank">
    <b>MyTraceLight</b>
  </a>
</p>


[![Hex Package](https://img.shields.io/hexpm/v/mytracelight.svg)](https://hex.pm/packages/mytracelight)
[![Hex Docs](https://img.shields.io/badge/hex-docs-blue.svg)](https://hexdocs.pm/mytracelight)

This is the official MyTraceLight SDK for [MyTraceLight].

*💁: This README documents unreleased features (from the `master` branch). For documentation on the current release, see [the official documentation][docs].*

## Getting Started

### Install

To use MyTraceLight in your project, add it as a dependency in your `mix.exs` file.

MyTraceLight does not install a JSON library nor an HTTP client by itself. MyTraceLight will default to the [built-in `JSON`](https://hexdocs.pm/elixir/JSON.html) for JSON and [Finch] for HTTP requests, but can be configured to use other ones. To use the default ones, do:

```elixir
defp deps do
  [
    # ...

    {:mytracelight, "~> 14.1"},
    {:jason, "~> 1.4"},
    {:finch, "~> 0.21"}
  ]
end
```

> [!WARNING]
> If you're using an Elixir version before 1.18, the MyTraceLight SDK will default to [Jason] as the JSON library. However, you **must** add it to your dependencies:
>
> ```elixir
> defp deps do
>   [
>     # ...
>     {:mytracelight, "~> 14.1"},
>     {:jason, "~> 1.4"},
>     {:finch, "~> 0.21"}
>   ]
> end
> ```

### Configuration

MyTraceLight has a range of configuration options, but most applications will have a configuration that looks like the following:

```elixir
# config/config.exs
config :mytracelight,
  dsn: "https://public_key@app.mytracelight.my.id/1",
  environment_name: config_env(),
  enable_source_code_context: true,
  root_source_code_paths: [File.cwd!()]
```

### Usage

This library comes with a [`:logger` handler][logger-handlers],
[`MyTraceLight.LoggerHandler`](https://hexdocs.pm/mytracelight/MyTraceLight.LoggerHandler.html), that does two
things: it reports crashes (and, optionally, `Logger` messages) to MyTraceLight as **error events**,
and it forwards log entries to [MyTraceLight's Logs UI](https://docs.mytracelight.my.id/develop/sdk/telemetry/logs/)
as **structured logs**.

Set the `:logs` option in your MyTraceLight config and the SDK **attaches the handler
automatically** — you don't need to touch your `:logger` configuration or your
`application.ex`. Without `:logs`, the handler is not attached at all. The two features
have separate opt-ins: `:level` turns on structured logs, and `:capture_log_messages`
turns on reporting standalone `Logger` messages as error events:

```elixir
# config/prod.exs
config :mytracelight,
  # ...your other MyTraceLight config...
  logs: [
    # Structured logs sent to MyTraceLight's Logs UI.
    level: :info,
    metadata: [:request_id],
    # Also turn standalone Logger messages into MyTraceLight error events.
    # Omit these to only report crashes as error events.
    capture_log_messages: true,
    capture_level: :error,
    capture_metadata: [:request_id]
  ]
```

With the configuration above, `Logger.info/1` and higher are sent to the Logs UI, while
`Logger.error/1` and higher are *also* captured as error events (crashes are always reported).

#### Advanced: configuring the handler manually

If you want full control over the handler's options (such as `:rate_limiting` or
`:tags_from_metadata`), you can add the handler yourself. Doing so replaces the
auto-attached one:

```elixir
# config/prod.exs
config :my_app, :logger, [
  {:handler, :my_mytracelight_handler, MyTraceLight.LoggerHandler, %{
    config: %{
      metadata: [:file, :line],
      rate_limiting: [max_events: 10, interval: _1_second = 1_000],
      # Logs all messages with level `:error` and above to MyTraceLight.
      # Remove :capture_log_messages and :level if you only want to report crashes.
      capture_log_messages: true,
      level: :error
    }
  }}
]
```

And then add your logger when your application starts:

```elixir
# lib/my_app/application.ex
def start(_type, _args) do
  Logger.add_handlers(:my_app)

  # ...
end
```

Alternatively, you can skip the `:logger` configuration and add the handler directly
to your application's `start/2` callback:

```elixir
# lib/my_app/application.ex
def start(_type, _args) do
  :logger.add_handler(:my_mytracelight_handler, MyTraceLight.LoggerHandler, %{
    config: %{
      metadata: [:file, :line],
      rate_limiting: [max_events: 10, interval: _1_second = 1_000],
      capture_log_messages: true,
      level: :error
    }
  })

  # ...
end
```

See all logger configuration options [here](https://hexdocs.pm/mytracelight/MyTraceLight.LoggerHandler.html).

#### Capture exceptions manually

Sometimes you want to capture specific exceptions manually. To do so, use [`MyTraceLight.capture_exception/2`](https://hexdocs.pm/mytracelight/MyTraceLight.html#capture_exception/2).

```elixir
try do
  ThisWillError.really()
rescue
  my_exception ->
    MyTraceLight.capture_exception(my_exception, stacktrace: __STACKTRACE__)
end
```

Sometimes you want to capture **messages** that are not exceptions. To do that, use [`MyTraceLight.capture_message/2`](https://hexdocs.pm/mytracelight/MyTraceLight.html#capture_exception/2):

```elixir
MyTraceLight.capture_message("custom_event_name", extra: %{extra: information})
```

To learn more about how to use this SDK, refer to [the documentation][docs].

#### Testing Your Configuration

To ensure you've set up your configuration correctly we recommend running the
included Mix task. It can be tested on different Mix environments and will tell you if it is not currently configured to send events in that environment:

```bash
MIX_ENV=dev mix mytracelight.send_test_event
```

### Testing with MyTraceLight

In some cases, you may want to _test_ that certain actions in your application cause a report to be sent to MyTraceLight. MyTraceLight itself does this by using [Bypass]. It is important to note that when modifying the environment configuration the test case should not be run asynchronously, since you are modifying **global configuration**. Not returning the environment configuration to its original state could also affect other tests depending on how the MyTraceLight configuration interacts with them. A good way to make sure to revert the environment is to use the [`on_exit/2`][exunit-on-exit] callback that ships with ExUnit.

For example:

```elixir
test "add/2 does not raise but sends an event to MyTraceLight when given bad input" do
  bypass = Bypass.open()

  Bypass.expect(bypass, fn conn ->
    assert {:ok, _body, conn} = Plug.Conn.read_body(conn)
    Plug.Conn.resp(conn, 200, ~s<{"id": "340"}>)
  end)

  MyTraceLight.put_config(:dsn, "http://public:secret@localhost:#{bypass.port}/1")
  MyTraceLight.put_config(:send_result, :sync)

  on_exit(fn ->
    MyTraceLight.put_config(:dsn, nil)
    MyTraceLight.put_config(:send_result, :none)
  end)

  MyModule.add(1, "a")
end
```

When testing, you will also want to set the `:send_result` type to `:sync`, so that sending MyTraceLight events blocks until the event is sent.

## Integrations

  * [Phoenix and Plug][setup-phoenix-and-plug]

## Contributing to the SDK

Please make sure to read the [CONTRIBUTING.md](CONTRIBUTING.md) before making a pull request.

Thanks to everyone who has contributed to this project so far.

<a href="https://github.com/Endless-Creative-Corp/mytracelight-elixir/graphs/contributors">
  <img src="https://contributors-img.web.app/image?repo=Endless-Creative-Corp/mytracelight-elixir" />
</a>

## Getting Help/Support


## Resources

  * [![Documentation](https://img.shields.io/badge/documentation-hexdocs.svg)][docs]
  * [![Forum](https://img.shields.io/badge/forum-mytracelight-green.svg)](https://forum.mytracelight.my.id/c/sdks)
  * [![Stack Overflow](https://img.shields.io/badge/stack%20overflow-mytracelight-green.svg)](http://stackoverflow.com/questions/tagged/mytracelight)

## License

Licensed under the MIT license, see [`LICENSE`](./LICENSE).

[MyTraceLight]: http://mytracelight.my.id/
[Jason]: https://github.com/michalmuskala/jason
[Finch]: https://github.com/sneako/finch
[Bypass]: https://github.com/PSPDFKit-labs/bypass
[docs]: https://hexdocs.pm/mytracelight/readme.html
[logger-handlers]: https://www.erlang.org/doc/apps/kernel/logger_chapter#handlers
[setup-phoenix-and-plug]: https://hexdocs.pm/mytracelight/setup-with-plug-and-phoenix.html
[exunit-on-exit]: https://hexdocs.pm/ex_unit/ExUnit.Callbacks.html#on_exit/2
