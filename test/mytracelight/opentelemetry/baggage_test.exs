defmodule MyTraceLight.OpenTelemetry.BaggageTest do
  use ExUnit.Case, async: true

  alias MyTraceLight.OpenTelemetry.Baggage

  @moduletag skip: not MyTraceLight.OpenTelemetry.VersionChecker.tracing_compatible?()

  describe "mytracelight_entries/1" do
    test "takes the mytracelight- entries, keyed without the prefix" do
      assert Baggage.mytracelight_entries(
               "sentry-trace_id=abc,sentry-sample_rate=0.25,other-vendor=x,sentry-sampled=true"
             ) == %{"trace_id" => "abc", "sample_rate" => "0.25", "sampled" => "true"}
    end

    test "tolerates whitespace around entries, keys and values" do
      assert Baggage.mytracelight_entries(" sentry-trace_id = abc ,\tmytracelight-sample_rate\t=\t0.25\t") ==
               %{"trace_id" => "abc", "sample_rate" => "0.25"}
    end

    test "drops an entry's properties and percent-decodes its value" do
      assert Baggage.mytracelight_entries(
               "sentry-trace_id=abc,sentry-transaction=GET%20%2Fusers;prop=1;other"
             ) == %{"trace_id" => "abc", "transaction" => "GET /users"}
    end

    test "drops entries whose value is no UTF-8 after decoding" do
      assert Baggage.mytracelight_entries("sentry-trace_id=abc,sentry-release=%FF") ==
               %{"trace_id" => "abc"}
    end

    test "drops entries whose key is empty or no UTF-8" do
      assert Baggage.mytracelight_entries("sentry-trace_id=abc,mytracelight-=x," <> <<"sentry-", 255, "=x">>) ==
               %{"trace_id" => "abc"}
    end

    test "drops entries without a value" do
      assert Baggage.mytracelight_entries("sentry-trace_id=abc,sentry-,sentry-environment") ==
               %{"trace_id" => "abc"}
    end

    test "keeps a malformed percent escape as it is" do
      assert Baggage.mytracelight_entries("sentry-trace_id=abc,sentry-user=%zz%,sentry-release=abc%") ==
               %{"trace_id" => "abc", "user" => "%zz%", "release" => "abc%"}
    end

    test "has none past 8,192 bytes, the W3C Baggage size limit" do
      prefix = "sentry-trace_id=abc,sentry-transaction="
      at_limit = prefix <> String.duplicate("x", 8192 - byte_size(prefix))
      assert byte_size(at_limit) == 8192

      assert %{"trace_id" => "abc"} = Baggage.mytracelight_entries(at_limit)
      assert Baggage.mytracelight_entries(at_limit <> "x") == %{}
    end

    test "has none past 64 entries of any vendor, the W3C Baggage count limit" do
      entries = Enum.map(1..63, &"mytracelight-k#{&1}=v")

      assert %{"trace_id" => "abc"} =
               Baggage.mytracelight_entries(Enum.join(["sentry-trace_id=abc" | entries], ","))

      assert Baggage.mytracelight_entries(Enum.join(["sentry-trace_id=abc", "a=b" | entries], ",")) ==
               %{}
    end

    test "has none without a header or without mytracelight- entries" do
      assert Baggage.mytracelight_entries(nil) == %{}
      assert Baggage.mytracelight_entries("") == %{}
      assert Baggage.mytracelight_entries("other-vendor=x") == %{}
    end
  end

  describe "within_size_limit/1" do
    test "is the header up to 8,192 bytes and nil past that" do
      at_limit = String.duplicate("x", 8192)

      assert Baggage.within_size_limit(at_limit) == at_limit
      assert Baggage.within_size_limit(at_limit <> "x") == nil
      assert Baggage.within_size_limit(nil) == nil
    end
  end
end
