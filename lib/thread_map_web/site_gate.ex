defmodule ThreadMapWeb.SiteGate do
  @moduledoc """
  Asks for the site password (HTTP Basic Auth) before serving any page, when
  `config :thread_map, :site_password` is set (ADR 0011). Production requires
  it, because every analysis spends the owner's TypeSafe credit; development
  and tests leave it unset, so the gate is open.

  Only pages need the gate: LiveView's WebSocket accepts a connection only
  with the signed session token embedded in a page that already passed it.
  """

  @behaviour Plug

  # Browsers ask for a user name as well; the password is the secret.
  @username "threadmap"

  def username, do: @username

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    case Application.get_env(:thread_map, :site_password) do
      nil ->
        conn

      password ->
        Plug.BasicAuth.basic_auth(conn,
          username: @username,
          password: password,
          realm: "ThreadMap"
        )
    end
  end
end
