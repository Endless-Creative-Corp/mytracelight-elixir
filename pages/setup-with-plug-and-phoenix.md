# Setup with Plug and Phoenix

You can enrich errors in Plug (and Phoenix) applications with `MyTraceLight.PlugContext`. `MyTraceLight.PlugContext` adds contextual metadata from the current request which is then included in errors.

## For Phoenix Applications

If you are using Phoenix:

  1. Add `MyTraceLight.PlugContext` below `Plug.Parsers`

```diff
 defmodule MyAppWeb.Endpoint
   use Phoenix.Endpoint, otp_app: :my_app

   # ...

   plug Plug.Parsers,
     parsers: [:urlencoded, :multipart, :json],
     pass: ["*/*"],
     json_decoder: Phoenix.json_library()

+  plug MyTraceLight.PlugContext
```

  1. If you're using Cowboy, also add `MyTraceLight.PlugCapture` above the `use Phoenix.Endpoint` line in your endpoint file
  
```diff
 defmodule MyAppWeb.Endpoint
+  use MyTraceLight.PlugCapture
   use Phoenix.Endpoint, otp_app: :my_app

   # ...
```

If you're also using [Phoenix LiveView](https://github.com/phoenixframework/phoenix_live_view), consider also setting up your LiveViews to use the `MyTraceLight.LiveViewHook` hook:

```elixir
defmodule MyAppWeb do
  def live_view do
    quote do
      use Phoenix.LiveView

      on_mount MyTraceLight.LiveViewHook
    end
  end
end
```

### Capturing User Feedback

If you would like to capture user feedback as described [here](https://docs.mytracelight.my.id/platforms/elixir/enriching-events/user-feedback/), the `MyTraceLight.get_last_event_id_and_source/0` function can be used to see if MyTraceLight has sent an event within the current Plug process (and get the source of that event). `:plug` will be the source for events coming from `MyTraceLight.PlugCapture`. The options described in the MyTraceLight documentation linked above can be encoded into the response as well.

An example Phoenix application setup that displays the user feedback form on 500 responses on requests accepting HTML could look like this:

```elixir
defmodule MyAppWeb.ErrorView do
  # ...

  def render("500.html", _assigns) do
    case MyTraceLight.get_last_event_id_and_source() do
      {event_id, :plug} when is_binary(event_id) ->
        opts = JSON.encode!(%{eventId: event_id})

        ~E"""
          <script src="https://browser.sentry-cdn.com/5.9.1/bundle.min.js" integrity="sha384-/x1aHz0nKRd6zVUazsV6CbQvjJvr6zQL2CHbQZf3yoLkezyEtZUpqUNnOLW9Nt3v" crossorigin="anonymous"></script>
          <script>
            MyTraceLight.init({ dsn: '<%= MyTraceLight.Config.dsn() %>' });
            MyTraceLight.showReportDialog(<%= raw opts %>)
          </script>
        """

      _ ->
        "Error"
    end
  end
end
```

## For Plug Applications

If you are in a non-Phoenix Plug application:

  1. Add `MyTraceLight.PlugContext` below `Plug.Parsers` (if it is in your stack)

```diff
 defmodule MyApp.Router do
   use Plug.Router

   # ...

   plug Plug.Parsers,
     parsers: [:urlencoded, :multipart]

+  plug MyTraceLight.PlugContext
```

  1. If you're using Cowboy, add `MyTraceLight.PlugCapture` at the top of your Plug application

```diff
 defmodule MyApp.Router do
   use Plug.Router
+  use MyTraceLight.PlugCapture

   # ...
```