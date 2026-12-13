import Config

config :mytracelight,
  dsn: nil,
  environment_name: :test,
  test_mode: true,
  send_result: :sync,
  client: MyTraceLight.HackneyClient,
  metrics: [runtime: [enabled: true]]

config :logger, level: :warning
