# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :thread_map,
  generators: [timestamp_type: :utc_datetime]

# Model adapters for each pipeline role (ADR 0003). Tests replace them with fakes.
# Jev chooses claims, labels and key points from commenters' own sentences, so
# no generative LLM is needed (ADR 0007); only embeddings use another model.
config :thread_map, :models,
  embedder: ThreadMap.Models.OpenAICompatible,
  matcher: ThreadMap.Models.Jev,
  proposer: ThreadMap.Models.Jev,
  summarizer: ThreadMap.Models.Jev

# Concurrent calls per model service (placeholders, tuned during the prototype)
config :thread_map, :model_concurrency, matcher: 16, local_llm: 4, embedder: 8

# Configure the endpoint
config :thread_map, ThreadMapWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: ThreadMapWeb.ErrorHTML, json: ThreadMapWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: ThreadMap.PubSub,
  live_view: [signing_salt: "6y1wwYYq"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  thread_map: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.3",
  thread_map: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
