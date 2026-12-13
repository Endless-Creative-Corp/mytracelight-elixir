defmodule MyTraceLight.TestHelpers do
  import ExUnit.Assertions

  @spec decode!(String.t()) :: term()
  def decode!(binary) do
    assert {:ok, data} = MyTraceLight.JSON.decode(binary, MyTraceLight.Config.json_library())
    data
  end

  @spec decode!(term()) :: String.t()
  def encode!(data) do
    assert {:ok, binary} = MyTraceLight.JSON.encode(data, MyTraceLight.Config.json_library())
    binary
  end

  @spec put_test_config(keyword()) :: :ok
  def put_test_config(config) when is_list(config) do
    MyTraceLight.Test.Config.put(config)
  end

  @spec set_mix_shell(module()) :: :ok
  def set_mix_shell(shell) do
    mix_shell = Mix.shell()
    ExUnit.Callbacks.on_exit(fn -> Mix.shell(mix_shell) end)
    Mix.shell(shell)
    :ok
  end

  @spec all_config() :: keyword()
  def all_config do
    Enum.sort(for {{:mytracelight_config, key}, value} <- :persistent_term.get(), do: {key, value})
  end

  @spec setup_bypass(keyword()) :: %{bypass: Bypass.t()}
  def setup_bypass(extra_config \\ []) do
    bypass = Bypass.open()

    # Stub all envelope requests by default so tests that don't explicitly
    # collect envelopes won't fail from background OTel span sends.
    Bypass.stub(bypass, "POST", "/api/1/envelope/", fn conn ->
      Plug.Conn.resp(conn, 200, ~s<{"id": "#{MyTraceLight.UUID.uuid4_hex()}"}>)
    end)

    config =
      [
        dsn: "http://public:secret@localhost:#{bypass.port}/1",
        finch_request_opts: [receive_timeout: 2000]
      ]
      |> Keyword.merge(extra_config)

    put_test_config(config)
    %{bypass: bypass}
  end

  # Bypass envelope helpers — delegated to MyTraceLight.Test

  defdelegate decode_envelope!(binary), to: MyTraceLight.Test
  defdelegate extract_events(envelope_items_list), to: MyTraceLight.Test
  defdelegate extract_transactions(envelope_items_list), to: MyTraceLight.Test
  defdelegate extract_log_items(envelope_items_list), to: MyTraceLight.Test
  defdelegate extract_check_ins(envelope_items_list), to: MyTraceLight.Test
  defdelegate extract_metric_items(envelope_items_list), to: MyTraceLight.Test
  defdelegate collect_mytracelight_events(ref, count), to: MyTraceLight.Test
  defdelegate collect_mytracelight_events(ref, count, opts), to: MyTraceLight.Test
  defdelegate collect_mytracelight_transactions(ref, count), to: MyTraceLight.Test
  defdelegate collect_mytracelight_transactions(ref, count, opts), to: MyTraceLight.Test
  defdelegate collect_mytracelight_logs(ref, count), to: MyTraceLight.Test
  defdelegate collect_mytracelight_logs(ref, count, opts), to: MyTraceLight.Test
  defdelegate collect_mytracelight_check_ins(ref, count), to: MyTraceLight.Test
  defdelegate collect_mytracelight_check_ins(ref, count, opts), to: MyTraceLight.Test
  defdelegate collect_mytracelight_metric_items(ref, count), to: MyTraceLight.Test
  defdelegate collect_mytracelight_metric_items(ref, count, opts), to: MyTraceLight.Test

  def setup_bypass_envelope_collector(bypass, opts \\ []),
    do: MyTraceLight.Test.setup_bypass_envelope_collector(bypass, opts)

  def collect_envelopes(ref, expected_count, opts \\ []),
    do: MyTraceLight.Test.collect_envelopes(ref, expected_count, opts)
end
