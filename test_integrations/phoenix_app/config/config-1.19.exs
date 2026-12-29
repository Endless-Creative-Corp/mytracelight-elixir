import Config

# See: https://github.com/Endless-Creative-Corp/mytracelight-elixir/issues/951
config :mytracelight,
  enable_source_code_context: true,
  root_source_code_paths: [File.cwd!()],
  source_code_exclude_patterns: [~r/_build/E, ~r/deps/E, ~r/priv/E, ~r/test/E]
