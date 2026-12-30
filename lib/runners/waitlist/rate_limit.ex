defmodule Runners.Waitlist.RateLimit do
  @moduledoc """
  Counts waitlist join attempts per client IP inside a sliding window.
  """

  use GenServer

  @table :waitlist_rate_limit

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, :ok, name: __MODULE__)
  end

  @doc """
  Records an attempt for `ip`.

  Returns `:ok` while the IP is under the configured limit, otherwise
  `:error`.
  """
  def check(ip) when is_binary(ip) do
    GenServer.call(__MODULE__, {:check, ip})
  end

  @doc """
  Clears recorded attempts. Used by tests.
  """
  def reset do
    GenServer.call(__MODULE__, :reset)
  end

  @impl true
  def init(:ok) do
    table =
      :ets.new(@table, [
        :named_table,
        :public,
        :set,
        read_concurrency: true
      ])

    {:ok, table}
  end

  @impl true
  def handle_call({:check, ip}, _from, table) do
    now = System.system_time(:millisecond)
    window = window_ms()
    limit = limit()
    cutoff = now - window

    recent =
      case :ets.lookup(table, ip) do
        [{^ip, stamps}] -> Enum.filter(stamps, &(&1 > cutoff))
        [] -> []
      end

    if length(recent) >= limit do
      :ets.insert(table, {ip, recent})
      {:reply, :error, table}
    else
      :ets.insert(table, {ip, [now | recent]})
      {:reply, :ok, table}
    end
  end

  def handle_call(:reset, _from, table) do
    :ets.delete_all_objects(table)
    {:reply, :ok, table}
  end

  defp limit do
    :runners
    |> Application.get_env(:waitlist_rate_limit, [])
    |> Keyword.get(:limit, 8)
  end

  defp window_ms do
    :runners
    |> Application.get_env(:waitlist_rate_limit, [])
    |> Keyword.get(:window_ms, 600_000)
  end
end
