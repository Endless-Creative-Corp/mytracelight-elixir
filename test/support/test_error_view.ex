defmodule MyTraceLight.ErrorView do
  use Phoenix.Component

  import Phoenix.HTML, only: [raw: 1]

  alias MyTraceLight.TestHelpers

  def render(_, _) do
    case MyTraceLight.get_last_event_id_and_source() do
      {event_id, :plug} ->
        opts =
          %{title: "Testing", eventId: event_id}
          |> TestHelpers.encode!()

        assigns = %{opts: opts}

        ~H"""
        <script src="https://mytracelight.my.id/cdn/js/11.27.0/bundle.min.js" crossorigin="anonymous"></script>
        <script>
        MyTraceLight.init({ dsn: '<%= inspect(MyTraceLight.Config.dsn()) %>' });
        MyTraceLight.showReportDialog(<%= raw @opts %>)
        </script>
        """

      _ ->
        "error"
    end
  end
end
