defmodule MyTraceLight.ConfigObanTagsToMyTraceLightTagsTest do
  use ExUnit.Case, async: false

  import MyTraceLight.TestHelpers

  describe "oban_tags_to_mytracelight_tags configuration validation" do
    defmodule TestTagsTransform do
      def transform(_job), do: %{"one_tag" => "one_tag_value"}
    end

    test "accepts nil" do
      assert :ok = put_test_config(integrations: [oban: [oban_tags_to_mytracelight_tags: nil]])
      assert MyTraceLight.Config.integrations()[:oban][:oban_tags_to_mytracelight_tags] == nil
    end

    test "accepts function with arity 1" do
      fun = fn _job -> [] end
      assert :ok = put_test_config(integrations: [oban: [oban_tags_to_mytracelight_tags: fun]])
      assert MyTraceLight.Config.integrations()[:oban][:oban_tags_to_mytracelight_tags] == fun
    end

    test "accepts MFA tuple with exported function" do
      assert :ok =
               put_test_config(
                 integrations: [
                   oban: [oban_tags_to_mytracelight_tags: {TestTagsTransform, :transform}]
                 ]
               )

      assert MyTraceLight.Config.integrations()[:oban][:oban_tags_to_mytracelight_tags] ==
               {TestTagsTransform, :transform}
    end

    test "rejects MFA tuple with non-exported function" do
      assert_raise ArgumentError, ~r/function.*is not exported/, fn ->
        put_test_config(
          integrations: [
            oban: [oban_tags_to_mytracelight_tags: {TestTagsTransform, :non_existent}]
          ]
        )
      end
    end

    test "rejects function with wrong arity" do
      fun = fn -> ["one_tag"] end

      assert_raise ArgumentError, ~r/expected :oban_tags_to_mytracelight_tags to be/, fn ->
        put_test_config(integrations: [oban: [oban_tags_to_mytracelight_tags: fun]])
      end
    end

    test "rejects invalid types" do
      assert_raise ArgumentError, ~r/expected :oban_tags_to_mytracelight_tags to be/, fn ->
        put_test_config(integrations: [oban: [oban_tags_to_mytracelight_tags: "invalid"]])
      end

      assert_raise ArgumentError, ~r/expected :oban_tags_to_mytracelight_tags to be/, fn ->
        put_test_config(integrations: [oban: [oban_tags_to_mytracelight_tags: 123]])
      end

      assert_raise ArgumentError, ~r/expected :oban_tags_to_mytracelight_tags to be/, fn ->
        put_test_config(integrations: [oban: [oban_tags_to_mytracelight_tags: []]])
      end
    end
  end

  describe "should_report_error_callback configuration validation" do
    test "accepts nil" do
      assert :ok = put_test_config(integrations: [oban: [should_report_error_callback: nil]])
      assert MyTraceLight.Config.integrations()[:oban][:should_report_error_callback] == nil
    end

    test "accepts function with arity 2" do
      fun = fn _worker, _job -> true end
      assert :ok = put_test_config(integrations: [oban: [should_report_error_callback: fun]])
      assert MyTraceLight.Config.integrations()[:oban][:should_report_error_callback] == fun
    end

    test "rejects function with wrong arity" do
      fun = fn _job -> true end

      assert_raise ArgumentError, ~r/invalid value for :should_report_error_callback/, fn ->
        put_test_config(integrations: [oban: [should_report_error_callback: fun]])
      end
    end

    test "rejects invalid types" do
      assert_raise ArgumentError, ~r/invalid value for :should_report_error_callback/, fn ->
        put_test_config(integrations: [oban: [should_report_error_callback: "invalid"]])
      end

      assert_raise ArgumentError, ~r/invalid value for :should_report_error_callback/, fn ->
        put_test_config(integrations: [oban: [should_report_error_callback: 123]])
      end

      assert_raise ArgumentError, ~r/invalid value for :should_report_error_callback/, fn ->
        put_test_config(integrations: [oban: [should_report_error_callback: []]])
      end
    end
  end

  describe "should_report_error_check_in_callback configuration validation" do
    test "accepts nil" do
      assert :ok =
               put_test_config(
                 integrations: [oban: [cron: [should_report_error_check_in_callback: nil]]]
               )

      assert MyTraceLight.Config.integrations()[:oban][:cron][
               :should_report_error_check_in_callback
             ] ==
               nil
    end

    test "accepts function with arity 2" do
      fun = fn _worker, _job -> true end

      assert :ok =
               put_test_config(
                 integrations: [oban: [cron: [should_report_error_check_in_callback: fun]]]
               )

      assert MyTraceLight.Config.integrations()[:oban][:cron][
               :should_report_error_check_in_callback
             ] ==
               fun
    end

    test "rejects function with wrong arity" do
      fun = fn _job -> true end

      assert_raise ArgumentError,
                   ~r/invalid value for :should_report_error_check_in_callback/,
                   fn ->
                     put_test_config(
                       integrations: [oban: [cron: [should_report_error_check_in_callback: fun]]]
                     )
                   end
    end

    test "rejects invalid types" do
      for invalid <- ["invalid", 123, []] do
        assert_raise ArgumentError,
                     ~r/invalid value for :should_report_error_check_in_callback/,
                     fn ->
                       put_test_config(
                         integrations: [
                           oban: [cron: [should_report_error_check_in_callback: invalid]]
                         ]
                       )
                     end
      end
    end
  end
end
