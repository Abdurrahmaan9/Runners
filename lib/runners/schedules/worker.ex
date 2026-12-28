defmodule Runners.Schedules.Worker do
  @moduledoc "Releases scheduled errands and creates repeating ones."

  use GenServer

  require Logger

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    send(self(), :tick)
    {:ok, nil}
  end

  @impl true
  def handle_info(:tick, state) do
    try do
      Enum.each(Runners.Schedules.tick(), fn task ->
        RunnersWeb.Realtime.broadcast_posted_task(task)
        RunnersWeb.Realtime.broadcast_task_updated(task, quiet: true)
      end)
    rescue
      exception -> Logger.error("schedule worker failed: #{Exception.message(exception)}")
    end

    Process.send_after(self(), :tick, 60_000)
    {:noreply, state}
  end
end
