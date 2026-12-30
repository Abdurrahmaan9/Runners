defmodule Runners.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      RunnersWeb.Telemetry,
      Runners.Repo,
      {Ecto.Migrator, repos: Application.fetch_env!(:runners, :ecto_repos)},
      {DNSCluster, query: Application.get_env(:runners, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Runners.PubSub},
      {Task.Supervisor, name: Runners.TaskSupervisor},
      Runners.Waitlist.RateLimit
    ]

    children =
      children ++
        redis_child() ++
        admin_seed_child() ++
        [RunnersWeb.Endpoint] ++
        schedule_child()

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Runners.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    RunnersWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  defp admin_seed_child do
    case Application.get_env(:runners, :admin_seed) do
      config when is_list(config) ->
        [{Task, fn -> Runners.Accounts.AdminSeed.run(config) end}]

      _missing ->
        []
    end
  end

  defp schedule_child do
    if Application.get_env(:runners, :schedule_worker, true),
      do: [Runners.Schedules.Worker],
      else: []
  end

  defp redis_child do
    case Application.get_env(:runners, :redis_url) do
      url when is_binary(url) and url != "" ->
        [{Redix, {url, [name: Runners.Redis]}}]

      _missing ->
        []
    end
  end
end
