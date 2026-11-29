import Config

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :thread_map, ThreadMapWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "0WBIDgwkj27n7lvu12GO9lxJyp3irST8s/20Zbt/HRNWmV5/myEcHrg11ZjoqH9S",
  server: false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# Every model goes through the scripted fake in tests; retries do not wait.
config :thread_map, :models,
  embedder: ThreadMap.Fakes.Scripted,
  matcher: ThreadMap.Fakes.Scripted,
  proposer: ThreadMap.Fakes.Scripted,
  summarizer: ThreadMap.Fakes.Scripted,
  retry_delays: [0, 0]

# Adapter contract tests answer HTTP from Req.Test stubs, never the network.
config :thread_map, ThreadMap.Models.Jev,
  api_key: "test-key",
  req_options: [plug: {Req.Test, ThreadMap.Models.Jev}, retry: false]

config :thread_map, ThreadMap.Models.OpenAICompatible,
  llm_base_url: "http://llm.test",
  llm_model: "test-llm",
  embedding_base_url: "http://embed.test",
  embedding_model: "test-embed",
  req_options: [plug: {Req.Test, ThreadMap.Models.OpenAICompatible}, retry: false]

config :thread_map, ThreadMap.Sources.HackerNews,
  req_options: [plug: {Req.Test, ThreadMap.Sources.HackerNews}, retry: false]

config :thread_map, ThreadMap.Sources.Lobsters,
  req_options: [plug: {Req.Test, ThreadMap.Sources.Lobsters}, retry: false]

config :thread_map, ThreadMap.Sources.Discourse,
  req_options: [plug: {Req.Test, ThreadMap.Sources.Discourse}, retry: false]

# Forum hosts in tests resolve to one public documentation address, never DNS.
config :thread_map, ThreadMap.Sources.PublicAddress, resolver: &ThreadMap.TestResolver.lookup/1

config :thread_map, ThreadMap.Sources.Bluesky,
  req_options: [plug: {Req.Test, ThreadMap.Sources.Bluesky}, retry: false]
