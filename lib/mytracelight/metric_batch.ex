defmodule MyTraceLight.MetricBatch do
  @moduledoc """
  A batch of metric events to be sent in a single envelope item.

  According to the MyTraceLight Metrics Protocol, metrics are sent in batches
  within a single envelope item with content type `application/vnd.mytracelight.items.trace-metric+json`.
  """

  alias MyTraceLight.Metric

  @type t() :: %__MODULE__{
          metrics: [Metric.t()]
        }

  @enforce_keys [:metrics]
  defstruct [:metrics]
end
