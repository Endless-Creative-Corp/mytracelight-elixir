defmodule MyTraceLight.Integrations.Quantum.CronTest do
  use MyTraceLight.Case, async: false

  alias MyTraceLight.Integrations.CheckInIDMappings

  import ExUnit.CaptureLog
  import MyTraceLight.Test.Assertions
  import MyTraceLight.TestHelpers

  alias MyTraceLight.Test, as: MyTraceLightTest

  defmodule Scheduler do
    use Quantum, otp_app: :mytracelight
  end

  setup_all do
    MyTraceLight.Integrations.Quantum.Cron.attach_telemetry_handler()
  end

  setup do
    MyTraceLightTest.setup_mytracelight(
      dedup_events: false,
      environment_name: "test",
      collect_envelopes: [type: "check_in"]
    )
  end

  for event_type <- [:start, :stop, :exception] do
    test "ignores #{event_type} events without a cron meta", %{ref: ref} do
      :telemetry.execute([:quantum, :job, unquote(event_type)], %{}, %{
        job: Scheduler.new_job(name: :test_job)
      })

      refute_mytracelight_check_in(ref)
    end

    test "ignores #{event_type} events with a cron expr of @reboot", %{ref: ref} do
      :telemetry.execute([:quantum, :job, unquote(event_type)], %{}, %{
        job:
          Scheduler.new_job(
            name: :reboot_job,
            schedule: Crontab.CronExpression.Parser.parse!("@reboot")
          )
      })

      refute_mytracelight_check_in(ref)
    end
  end

  test "captures start events with monitor config", %{ref: ref} do
    span_ref = make_ref()

    :telemetry.execute([:quantum, :job, :start], %{}, %{
      job:
        Scheduler.new_job(
          name: :test_job,
          schedule: Crontab.CronExpression.Parser.parse!("@daily")
        ),
      telemetry_span_context: span_ref
    })

    [check_in_body] = MyTraceLightTest.collect_mytracelight_check_ins(ref, 1)
    id = CheckInIDMappings.lookup_or_insert_new("quantum-#{:erlang.phash2(span_ref)}")

    assert_mytracelight_report(check_in_body,
      check_in_id: id,
      status: "in_progress",
      monitor_slug: "quantum-test-job",
      duration: nil,
      environment: "test",
      monitor_config: %{
        "schedule" => %{
          "type" => "crontab",
          "value" => "0 0 * * * *"
        },
        "timezone" => "Etc/UTC"
      }
    )
  end

  test "uses default monitor configuration in MyTraceLight's config if present", %{ref: ref} do
    put_test_config(
      integrations: [
        monitor_config_defaults: [
          checkin_margin: 10,
          max_runtime: 42,
          failure_issue_threshold: 84
        ]
      ]
    )

    span_ref = make_ref()

    :telemetry.execute([:quantum, :job, :start], %{}, %{
      job:
        Scheduler.new_job(
          name: :test_job,
          schedule: Crontab.CronExpression.Parser.parse!("@daily"),
          timezone: "Europe/Rome"
        ),
      telemetry_span_context: span_ref
    })

    [check_in_body] = MyTraceLightTest.collect_mytracelight_check_ins(ref, 1)

    assert_mytracelight_report(check_in_body,
      monitor_config: %{
        "checkin_margin" => 10,
        "failure_issue_threshold" => 84,
        "max_runtime" => 42,
        "schedule" => %{
          "type" => "crontab",
          "value" => "0 0 * * * *"
        },
        "timezone" => "Europe/Rome"
      }
    )
  end

  test "captures exception events with monitor config", %{ref: ref} do
    span_ref = make_ref()
    id = CheckInIDMappings.lookup_or_insert_new("quantum-#{:erlang.phash2(span_ref)}")

    duration = System.convert_time_unit(12_099, :millisecond, :native)

    :telemetry.execute([:quantum, :job, :exception], %{duration: duration}, %{
      job:
        Scheduler.new_job(
          name: :test_job,
          schedule: Crontab.CronExpression.Parser.parse!("@daily"),
          timezone: "Europe/Rome"
        ),
      telemetry_span_context: span_ref
    })

    [check_in_body] = MyTraceLightTest.collect_mytracelight_check_ins(ref, 1)

    assert_mytracelight_report(check_in_body,
      check_in_id: id,
      status: "error",
      monitor_slug: "quantum-test-job",
      duration: 12.099,
      environment: "test",
      monitor_config: %{
        "schedule" => %{
          "type" => "crontab",
          "value" => "0 0 * * * *"
        },
        "timezone" => "Europe/Rome"
      }
    )
  end

  test "captures stop events with monitor config", %{ref: ref} do
    span_ref = make_ref()
    id = CheckInIDMappings.lookup_or_insert_new("quantum-#{:erlang.phash2(span_ref)}")

    duration = System.convert_time_unit(12_099, :millisecond, :native)

    :telemetry.execute([:quantum, :job, :stop], %{duration: duration}, %{
      job:
        Scheduler.new_job(
          name: :test_job,
          schedule: Crontab.CronExpression.Parser.parse!("@daily")
        ),
      telemetry_span_context: span_ref
    })

    [check_in_body] = MyTraceLightTest.collect_mytracelight_check_ins(ref, 1)

    assert_mytracelight_report(check_in_body,
      check_in_id: id,
      status: "ok",
      monitor_slug: "quantum-test-job",
      duration: 12.099,
      environment: "test",
      monitor_config: %{
        "schedule" => %{
          "type" => "crontab",
          "value" => "0 0 * * * *"
        },
        "timezone" => "Etc/UTC"
      }
    )
  end

  for {job_name, expected_slug} <- [
        {:some_job, "quantum-some-job"},
        {MyApp.MyJob, "quantum-my-app-my-job"}
      ] do
    test "works for a job named #{inspect(job_name)}", %{ref: ref} do
      span_ref = make_ref()
      _ = CheckInIDMappings.lookup_or_insert_new("quantum-#{:erlang.phash2(span_ref)}")

      duration = System.convert_time_unit(12_099, :millisecond, :native)

      :telemetry.execute([:quantum, :job, :stop], %{duration: duration}, %{
        job:
          Scheduler.new_job(
            name: unquote(job_name),
            schedule: Crontab.CronExpression.Parser.parse!("@daily")
          ),
        telemetry_span_context: span_ref
      })

      [check_in_body] = MyTraceLightTest.collect_mytracelight_check_ins(ref, 1)
      assert_mytracelight_report(check_in_body, monitor_slug: unquote(expected_slug))
    end
  end

  test "works for a job without the name", %{ref: ref} do
    span_ref = make_ref()
    _ = CheckInIDMappings.lookup_or_insert_new("quantum-#{:erlang.phash2(span_ref)}")

    duration = System.convert_time_unit(12_099, :millisecond, :native)

    log =
      capture_log([metadata: [:domain]], fn ->
        :telemetry.execute([:quantum, :job, :stop], %{duration: duration}, %{
          job: Scheduler.new_job(schedule: Crontab.CronExpression.Parser.parse!("@daily")),
          telemetry_span_context: span_ref
        })
      end)

    assert log =~
             "MyTraceLight cannot report Quantum cron jobs correctly if they don't have a :name"

    assert log =~ ~r/domain=(\w+\.)*mytracelight/

    [check_in_body] = MyTraceLightTest.collect_mytracelight_check_ins(ref, 1)
    assert_mytracelight_report(check_in_body, monitor_slug: "quantum-generic-job")
  end

  test "start event and same ref stop event have same check-in id", %{ref: ref} do
    span_ref = make_ref()
    id = CheckInIDMappings.lookup_or_insert_new("quantum-#{:erlang.phash2(span_ref)}")

    :telemetry.execute([:quantum, :job, :start], %{}, %{
      job: Scheduler.new_job(schedule: Crontab.CronExpression.Parser.parse!("@daily")),
      telemetry_span_context: span_ref
    })

    duration = System.convert_time_unit(12_099, :millisecond, :native)

    :telemetry.execute([:quantum, :job, :stop], %{duration: duration}, %{
      job: Scheduler.new_job(schedule: Crontab.CronExpression.Parser.parse!("@daily")),
      telemetry_span_context: span_ref
    })

    [start_body, stop_body] = MyTraceLightTest.collect_mytracelight_check_ins(ref, 2)

    assert_mytracelight_report(start_body, check_in_id: id)
    assert_mytracelight_report(stop_body, check_in_id: id)
    assert :ets.lookup(:mytracelight_cron_mappings, "quantum-#{:erlang.phash2(span_ref)}") == []
  end

  for event <- [:stop, :exception] do
    test "does not report a Quantum #{event} check-in after its id mapping expires", %{ref: ref} do
      span_ref = make_ref()
      cron_key = "quantum-#{:erlang.phash2(span_ref)}"

      job =
        Scheduler.new_job(
          name: :test_job,
          schedule: Crontab.CronExpression.Parser.parse!("@daily")
        )

      :telemetry.execute([:quantum, :job, :start], %{}, %{
        job: job,
        telemetry_span_context: span_ref
      })

      [start_body] = MyTraceLightTest.collect_mytracelight_check_ins(ref, 1)
      assert_mytracelight_report(start_body, status: "in_progress")

      expire_check_in_mapping!(cron_key)

      :telemetry.execute([:quantum, :job, unquote(event)], %{duration: 0}, %{
        job: job,
        telemetry_span_context: span_ref
      })

      refute_mytracelight_check_in(ref)
      assert :ets.lookup(:mytracelight_cron_mappings, cron_key) == []
    end
  end
end
