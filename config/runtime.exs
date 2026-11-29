import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/thread_map start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :thread_map, ThreadMapWeb.Endpoint, server: true
end

config :thread_map, ThreadMapWeb.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", "4000"))]

# THREADMAP_MODELS=jev: Jev for every judgment, with the demo's word-overlap
# embeddings for shortlisting, so no embedding server is needed.
if config_env() != :test and System.get_env("THREADMAP_MODELS") == "jev" do
  config :thread_map, :models,
    embedder: ThreadMap.Models.Demo,
    matcher: ThreadMap.Models.Jev,
    proposer: ThreadMap.Models.Jev,
    summarizer: ThreadMap.Models.Jev
end

if config_env() != :test and System.get_env("THREADMAP_MODELS") == "demo" do
  # Offline heuristics for trying the interface; groupings are not meaningful.
  config :thread_map, :models,
    embedder: ThreadMap.Models.Demo,
    matcher: ThreadMap.Models.Demo,
    proposer: ThreadMap.Models.Demo,
    summarizer: ThreadMap.Models.Demo
end

if config_env() != :test do
  # Jev (TypeSafe) as matcher; key from https://console.typesafe.ai
  config :thread_map, ThreadMap.Models.Jev,
    api_key: System.get_env("TYPESAFE_API_KEY"),
    model: System.get_env("JEV_MODEL", "jev-1.14.0")

  # Embeddings from an OpenAI-compatible server, such as llama.cpp's llama-server.
  # The LLM settings matter only if OpenAICompatible is configured as proposer (ADR 0007).
  config :thread_map, ThreadMap.Models.OpenAICompatible,
    llm_base_url: System.get_env("LLM_BASE_URL", "http://localhost:8080"),
    llm_model: System.get_env("LLM_MODEL", "local"),
    embedding_base_url: System.get_env("EMBEDDING_BASE_URL", "http://localhost:8081"),
    embedding_model: System.get_env("EMBEDDING_MODEL", "local"),
    api_key: System.get_env("LLM_API_KEY")
end

# Jev input tokens a day across all visitors (ADR 0018); unset means the
# default in ThreadMap.Budget. About 6,000 tokens per comment analyzed.
if config_env() != :test and System.get_env("THREADMAP_DAILY_TOKEN_BUDGET") do
  config :thread_map,
         :daily_token_budget,
         String.to_integer(System.get_env("THREADMAP_DAILY_TOKEN_BUDGET"))
end

if config_env() == :dev do
  # Reload browser tabs when matching files change.
  config :thread_map, ThreadMapWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/thread_map_web/router\.ex$"E,
        ~r"lib/thread_map_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if config_env() == :prod do
  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  # LiveView only accepts browser connections from this host (check_origin),
  # so a wrong or missing value would break every page; fail at startup instead.
  host =
    System.get_env("PHX_HOST") ||
      raise """
      environment variable PHX_HOST is missing.
      Set it to the public host name, e.g. my-app.gigalixirapp.com
      """

  # Every mode except the offline demo calls Jev.
  if System.get_env("THREADMAP_MODELS") != "demo" and
       System.get_env("TYPESAFE_API_KEY") in [nil, ""] do
    raise """
    environment variable TYPESAFE_API_KEY is missing.
    It is set from the GitHub secret of the same name on each deploy (ADR 0010).
    """
  end

  # Every page asks for this password (ADR 0011). Nothing limits guessing, so
  # a short password would be a weak gate; refuse to start with one.
  site_password = System.get_env("SITE_PASSWORD", "")

  if String.length(site_password) < 16 do
    raise """
    environment variable SITE_PASSWORD is missing or shorter than 16 characters.
    It is set from the GitHub secret of the same name on each deploy (ADR 0011).
    Generate one with: openssl rand -base64 24
    """
  end

  config :thread_map, :site_password, site_password

  config :thread_map, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :thread_map, ThreadMapWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://bandit.hexdocs.pm/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :thread_map, ThreadMapWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :thread_map, ThreadMapWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.
end
