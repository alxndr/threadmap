defmodule ThreadMap.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      ThreadMapWeb.Telemetry,
      {DNSCluster, query: Application.get_env(:thread_map, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: ThreadMap.PubSub},
      # One concurrency gate per model service, shared by every job
      %{
        id: ThreadMap.Models.Gates,
        start:
          {Supervisor, :start_link, [ThreadMap.Models.gate_children(), [strategy: :one_for_one]]},
        type: :supervisor
      },
      ThreadMap.Budget,
      {Task.Supervisor, name: ThreadMap.JobSupervisor},
      ThreadMap.Jobs,
      # Start to serve requests, typically the last entry
      ThreadMapWeb.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: ThreadMap.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    ThreadMapWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
