defmodule MyTraceLight.Attachment do
  @moduledoc """
  A struct to represent an **attachment**.

  You can send attachments over to MyTraceLight alongside an event. See:
  <https://app.mytracelight.my.id/docs>.

  To add attachments, use `MyTraceLight.Context.add_attachment/1`.
  """

  @typedoc """
  The type for the attachment struct.
  """
  @type t() :: %__MODULE__{
          filename: String.t(),
          data: binary(),
          attachment_type: String.t() | nil,
          content_type: String.t() | nil
        }

  @enforce_keys [:filename, :data]
  defstruct [:filename, :attachment_type, :content_type, :data]
end
