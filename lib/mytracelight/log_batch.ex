defmodule MyTraceLight.LogBatch do
  @moduledoc """
  A batch of log events to be sent in a single envelope item.

  According to the MyTraceLight Logs Protocol, log events are sent in batches
  within a single envelope item with content type `application/vnd.sentry.items.log+json`.
  """
  @moduledoc since: "12.0.0"

  alias MyTraceLight.LogEvent

  @type t() :: %__MODULE__{
          log_events: [LogEvent.t()]
        }

  @enforce_keys [:log_events]
  defstruct [:log_events]
end
