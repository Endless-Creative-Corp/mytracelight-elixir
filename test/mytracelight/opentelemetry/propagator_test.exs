defmodule MyTraceLight.OpenTelemetry.PropagatorTest do
  use MyTraceLight.Case, async: false

  import ExUnit.CaptureLog
  import MyTraceLight.TestHelpers

  alias MyTraceLight.OpenTelemetry.{Baggage, Propagator}

  @moduletag skip: not MyTraceLight.OpenTelemetry.VersionChecker.tracing_compatible?()

  if MyTraceLight.OpenTelemetry.VersionChecker.tracing_compatible?() do
    require OpenTelemetry.Tracer, as: Tracer
    require Record

    @fields Record.extract(:span_ctx, from_lib: "opentelemetry_api/include/opentelemetry.hrl")
    Record.defrecordp(:span_ctx, @fields)

    describe "fields/1" do
      test "returns the header fields used by the propagator" do
        assert Propagator.fields([]) == ["mytracelight-trace", "baggage"]
      end
    end

    describe "inject/4" do
      test "injects mytracelight-trace header from current span context" do
        trace_id = 0x1234567890ABCDEF1234567890ABCDEF
        span_id = 0x1234567890ABCDEF
        trace_flags = 1

        span_context =
          span_ctx(
            trace_id: trace_id,
            span_id: span_id,
            trace_flags: trace_flags,
            tracestate: [],
            is_valid: true,
            is_remote: false
          )

        ctx = Tracer.set_current_span(:otel_ctx.new(), span_context)

        setter = fn key, value, carrier ->
          Map.put(carrier, key, value)
        end

        carrier = Propagator.inject(ctx, %{}, setter, [])

        assert Map.has_key?(carrier, "mytracelight-trace")
        mytracelight_trace = Map.get(carrier, "mytracelight-trace")

        assert mytracelight_trace =~ ~r/^[0-9a-f]{32}-[0-9a-f]{16}-[01]$/
        assert String.ends_with?(mytracelight_trace, "-1")
      end

      test "does not inject when no span context is present" do
        ctx = :otel_ctx.new()

        setter = fn key, value, carrier ->
          Map.put(carrier, key, value)
        end

        carrier = Propagator.inject(ctx, %{}, setter, [])

        assert carrier == %{}
      end
    end

    describe "extract/5" do
      test "extracts mytracelight-trace header and sets remote span context" do
        mytracelight_trace_header = "1234567890abcdef1234567890abcdef-1234567890abcdef-1"

        getter = fn key, _carrier ->
          case key do
            "mytracelight-trace" -> mytracelight_trace_header
            "baggage" -> :undefined
            _ -> :undefined
          end
        end

        ctx = Propagator.extract(:otel_ctx.new(), %{}, nil, getter, [])

        span_ctx = Tracer.current_span_ctx(ctx)
        assert span_ctx != :undefined

        expected_trace_id = 0x1234567890ABCDEF1234567890ABCDEF
        expected_span_id = 0x1234567890ABCDEF

        assert span_ctx(span_ctx, :trace_id) == expected_trace_id
        assert span_ctx(span_ctx, :span_id) == expected_span_id
        assert span_ctx(span_ctx, :trace_flags) == 1
        assert span_ctx(span_ctx, :is_remote) == true
      end

      test "extracts mytracelight-trace without sampled flag" do
        mytracelight_trace_header = "1234567890abcdef1234567890abcdef-1234567890abcdef"

        getter = fn key, _carrier ->
          case key do
            "mytracelight-trace" -> mytracelight_trace_header
            _ -> :undefined
          end
        end

        ctx = Propagator.extract(:otel_ctx.new(), %{}, nil, getter, [])

        span_ctx = Tracer.current_span_ctx(ctx)
        assert span_ctx != :undefined

        assert span_ctx(span_ctx, :trace_flags) == 1
        assert span_ctx(span_ctx, :is_remote) == true
      end

      test "keeps the incoming sampling decision, sample rate and random value on the remote parent" do
        tracestate =
          extracted_tracestate(
            "1234567890abcdef1234567890abcdef-1234567890abcdef-1",
            "mytracelight-trace_id=1234567890abcdef1234567890abcdef,mytracelight-sample_rate=0.25,mytracelight-sample_rand=0.123456"
          )

        assert :otel_tracestate.get("mytracelight-sampled", tracestate) == "true"
        assert :otel_tracestate.get("mytracelight-sample_rate", tracestate) == "0.25"
        assert :otel_tracestate.get("mytracelight-sample_rand", tracestate) == "0.123456"
      end

      for {flag, sampled?} <- [{"1", true}, {"0", false}] do
        test "generates a random value consistent with an incoming sampled flag of #{flag} when the baggage has none" do
          tracestate =
            extracted_tracestate(
              "1234567890abcdef1234567890abcdef-1234567890abcdef-#{unquote(flag)}",
              "mytracelight-sample_rate=0.25"
            )

          {sample_rand, ""} =
            Float.parse(:otel_tracestate.get("mytracelight-sample_rand", tracestate))

          assert sample_rand >= 0.0 and sample_rand < 1.0
          assert sample_rand < 0.25 == unquote(sampled?)
        end
      end

      test "handles missing mytracelight-trace header" do
        getter = fn _key, _carrier -> :undefined end

        ctx = Propagator.extract(:otel_ctx.new(), %{}, nil, getter, [])

        assert Tracer.current_span_ctx(ctx) == :undefined
      end

      test "handles invalid mytracelight-trace header format" do
        invalid_headers = [
          "invalid",
          "1234-5678",
          "toolong1234567890abcdef1234567890abcdef-1234567890abcdef-1",
          "GGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGG-HHHHHHHHHHHHHHHH-1",
          "GGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGG-HHHHHHHHHHHHHHHH"
        ]

        for invalid_header <- invalid_headers do
          getter = fn key, _carrier ->
            case key do
              "mytracelight-trace" -> invalid_header
              _ -> :undefined
            end
          end

          ctx = Propagator.extract(:otel_ctx.new(), %{}, nil, getter, [])

          assert Tracer.current_span_ctx(ctx) == :undefined
        end
      end

      test "extracts and stores baggage header" do
        mytracelight_trace_header = "1234567890abcdef1234567890abcdef-1234567890abcdef-1"

        baggage_header =
          "mytracelight-trace_id=771a43a4192642f0b136d5159a501700," <>
            "mytracelight-public_key=49d0f7386ad645858ae85020e393bef3," <>
            "mytracelight-sample_rate=0.01337,mytracelight-user_id=Am%C3%A9lie"

        getter = fn key, _carrier ->
          case key do
            "mytracelight-trace" -> mytracelight_trace_header
            "baggage" -> baggage_header
            _ -> :undefined
          end
        end

        ctx = Propagator.extract(:otel_ctx.new(), %{}, nil, getter, [])

        stored_baggage = Baggage.get(ctx)
        assert stored_baggage == baggage_header
      end

      test "handles missing baggage header" do
        mytracelight_trace_header = "1234567890abcdef1234567890abcdef-1234567890abcdef-1"

        getter = fn key, _carrier ->
          case key do
            "mytracelight-trace" -> mytracelight_trace_header
            _ -> :undefined
          end
        end

        ctx = Propagator.extract(:otel_ctx.new(), %{}, nil, getter, [])

        stored_baggage = Baggage.get(ctx)
        assert stored_baggage == nil
      end
    end

    describe "baggage propagation" do
      test "injects baggage from context" do
        put_test_config(dsn: "http://public:secret@localhost:9000/1")

        trace_id = 0x1234567890ABCDEF1234567890ABCDEF
        span_id = 0x1234567890ABCDEF
        trace_flags = 1

        baggage_value =
          "mytracelight-trace_id=771a43a4192642f0b136d5159a501700,mytracelight-release=1.0.0"

        span_context =
          span_ctx(
            trace_id: trace_id,
            span_id: span_id,
            trace_flags: trace_flags,
            tracestate: [],
            is_valid: true,
            is_remote: false
          )

        ctx =
          :otel_ctx.new()
          |> Tracer.set_current_span(span_context)
          |> Baggage.put(baggage_value)

        setter = fn key, value, carrier ->
          Map.put(carrier, key, value)
        end

        carrier = Propagator.inject(ctx, %{}, setter, [])

        assert Map.has_key?(carrier, "mytracelight-trace")
        assert Map.get(carrier, "baggage") == baggage_value
      end

      test "does not inject baggage when not in context" do
        put_test_config(dsn: "http://public:secret@localhost:9000/1")

        trace_id = 0x1234567890ABCDEF1234567890ABCDEF
        span_id = 0x1234567890ABCDEF
        trace_flags = 1

        span_context =
          span_ctx(
            trace_id: trace_id,
            span_id: span_id,
            trace_flags: trace_flags,
            tracestate: [],
            is_valid: true,
            is_remote: false
          )

        ctx = Tracer.set_current_span(:otel_ctx.new(), span_context)

        setter = fn key, value, carrier ->
          Map.put(carrier, key, value)
        end

        carrier = Propagator.inject(ctx, %{}, setter, [])

        assert Map.has_key?(carrier, "mytracelight-trace")
        assert not Map.has_key?(carrier, "baggage")
      end
    end

    describe "integration with OpenTelemetry" do
      setup do
        put_test_config(send_result: :none)
        :ok
      end

      test "round-trip inject and extract preserves trace context" do
        Tracer.with_span "test_span" do
          ctx = :otel_ctx.get_current()
          span_ctx = Tracer.current_span_ctx(ctx)

          original_trace_id = span_ctx(span_ctx, :trace_id)
          original_span_id = span_ctx(span_ctx, :span_id)

          setter = fn key, value, carrier ->
            Map.put(carrier, key, value)
          end

          carrier = Propagator.inject(ctx, %{}, setter, [])

          getter = fn key, carrier ->
            Map.get(carrier, key, :undefined)
          end

          new_ctx = Propagator.extract(:otel_ctx.new(), carrier, nil, getter, [])
          new_span_ctx = Tracer.current_span_ctx(new_ctx)

          assert span_ctx(new_span_ctx, :trace_id) == original_trace_id
          assert span_ctx(new_span_ctx, :span_id) == original_span_id
        end
      end
    end

    describe "strict trace continuation integration" do
      test "org IDs match: trace is continued end-to-end" do
        put_test_config(
          dsn: "https://key@o99.ingest.mytracelight.my.id/123",
          strict_trace_continuation: false
        )

        mytracelight_trace = "1234567890abcdef1234567890abcdef-1234567890abcdef-1"
        baggage = "mytracelight-org_id=99,mytracelight-public_key=key"

        getter = fn
          "mytracelight-trace", _ -> mytracelight_trace
          "baggage", _ -> baggage
          _, _ -> :undefined
        end

        ctx = Propagator.extract(:otel_ctx.new(), %{}, nil, getter, [])

        assert Tracer.current_span_ctx(ctx) != :undefined
      end

      test "org ID mismatch: trace is NOT continued and a fresh context is returned" do
        put_test_config(
          dsn: "https://key@o99.ingest.mytracelight.my.id/123",
          strict_trace_continuation: false
        )

        mytracelight_trace = "1234567890abcdef1234567890abcdef-1234567890abcdef-1"
        baggage = "mytracelight-org_id=42,mytracelight-public_key=key"

        getter = fn
          "mytracelight-trace", _ -> mytracelight_trace
          "baggage", _ -> baggage
          _, _ -> :undefined
        end

        {ctx, log} =
          with_log([metadata: [:domain]], fn ->
            Propagator.extract(:otel_ctx.new(), %{}, nil, getter, [])
          end)

        assert Tracer.current_span_ctx(ctx) == :undefined

        assert log =~
                 "[MyTraceLight] Not continuing trace: org ID mismatch (sdk: \"99\", incoming: \"42\")"

        assert log =~ ~r/domain=(\w+\.)*mytracelight/
      end

      test "org ID mismatch: drops only MyTraceLight entries from OpenTelemetry baggage" do
        put_test_config(
          dsn: "https://key@o99.ingest.mytracelight.my.id/123",
          strict_trace_continuation: false
        )

        getter = fn
          "mytracelight-trace", _ -> "1234567890abcdef1234567890abcdef-1234567890abcdef-1"
          "baggage", _ -> "mytracelight-org_id=42,mytracelight-public_key=key,tenant=acme"
          _, _ -> :undefined
        end

        ctx =
          :otel_baggage.set(:otel_ctx.new(), %{
            "mytracelight-org_id" => "42",
            "mytracelight-public_key" => "key",
            "tenant" => "acme"
          })

        {ctx, _log} =
          with_log(fn -> Propagator.extract(ctx, %{}, nil, getter, []) end)

        assert Map.keys(:otel_baggage.get_all(ctx)) == ["tenant"]
      end

      test "strict=true, baggage missing org ID: trace is NOT continued" do
        put_test_config(
          dsn: "https://key@o99.ingest.mytracelight.my.id/123",
          strict_trace_continuation: true
        )

        mytracelight_trace = "1234567890abcdef1234567890abcdef-1234567890abcdef-1"
        baggage = "mytracelight-public_key=key"

        getter = fn
          "mytracelight-trace", _ -> mytracelight_trace
          "baggage", _ -> baggage
          _, _ -> :undefined
        end

        {ctx, log} =
          with_log([metadata: [:domain]], fn ->
            Propagator.extract(:otel_ctx.new(), %{}, nil, getter, [])
          end)

        assert Tracer.current_span_ctx(ctx) == :undefined

        assert log =~
                 "[MyTraceLight] Not continuing trace: org ID missing (strict mode) (sdk: \"99\", incoming: nil)"

        assert log =~ ~r/domain=(\w+\.)*mytracelight/
      end

      test "inject adds mytracelight-org_id to outgoing baggage when SDK org is configured" do
        put_test_config(dsn: "https://key@o99.ingest.mytracelight.my.id/123")

        Tracer.with_span "test_span" do
          baggage_value = "mytracelight-trace_id=abc,mytracelight-public_key=key"

          ctx =
            :otel_ctx.get_current()
            |> Baggage.put(baggage_value)

          setter = fn key, value, carrier -> Map.put(carrier, key, value) end
          carrier = Propagator.inject(ctx, %{}, setter, [])

          assert String.contains?(Map.get(carrier, "baggage", ""), "mytracelight-org_id=99")
        end
      end

      test "inject does not produce leading comma when baggage is empty string" do
        put_test_config(dsn: "https://key@o99.ingest.mytracelight.my.id/123")

        Tracer.with_span "test_span" do
          ctx =
            :otel_ctx.get_current()
            |> Baggage.put("")

          setter = fn key, value, carrier -> Map.put(carrier, key, value) end
          carrier = Propagator.inject(ctx, %{}, setter, [])

          injected_baggage = Map.get(carrier, "baggage", "")

          refute String.starts_with?(injected_baggage, ",")
          assert injected_baggage == "mytracelight-org_id=99"
        end
      end

      test "inject does not append mytracelight-org_id when baggage already has an empty mytracelight-org_id entry" do
        put_test_config(dsn: "https://key@o99.ingest.mytracelight.my.id/123")

        Tracer.with_span "test_span" do
          # A downstream service may forward baggage with mytracelight-org_id= (empty value).
          # We must not append a second mytracelight-org_id entry; the empty one should be
          # replaced (or at minimum, no duplicate should be produced).
          baggage_value =
            "mytracelight-trace_id=abc,mytracelight-org_id=,mytracelight-public_key=key"

          ctx =
            :otel_ctx.get_current()
            |> Baggage.put(baggage_value)

          setter = fn key, value, carrier -> Map.put(carrier, key, value) end
          carrier = Propagator.inject(ctx, %{}, setter, [])

          injected_baggage = Map.get(carrier, "baggage", "")

          # Must not produce two mytracelight-org_id entries
          assert length(String.split(injected_baggage, "mytracelight-org_id=")) == 2,
                 "expected exactly one mytracelight-org_id entry, got: #{inspect(injected_baggage)}"
        end
      end

      test "inject does not duplicate mytracelight-org_id when already present in baggage" do
        put_test_config(dsn: "https://key@o99.ingest.mytracelight.my.id/123")

        Tracer.with_span "test_span" do
          baggage_value = "mytracelight-trace_id=abc,mytracelight-org_id=99"

          ctx =
            :otel_ctx.get_current()
            |> Baggage.put(baggage_value)

          setter = fn key, value, carrier -> Map.put(carrier, key, value) end
          carrier = Propagator.inject(ctx, %{}, setter, [])

          injected_baggage = Map.get(carrier, "baggage", "")

          assert String.contains?(injected_baggage, "mytracelight-org_id=99")
          assert length(String.split(injected_baggage, "mytracelight-org_id=")) == 2
        end
      end
    end

    defp extracted_tracestate(mytracelight_trace, baggage) do
      getter = fn
        "mytracelight-trace", _carrier -> mytracelight_trace
        "baggage", _carrier -> baggage
        _key, _carrier -> :undefined
      end

      :otel_ctx.new()
      |> Propagator.extract(%{}, nil, getter, [])
      |> Tracer.current_span_ctx()
      |> span_ctx(:tracestate)
    end
  end
end
