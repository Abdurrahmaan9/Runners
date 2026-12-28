defmodule RunnersWeb.Realtime do
  @moduledoc """
  Pushes task events to Phoenix channels after the database write commits.
  """

  alias Runners.Contact
  alias Runners.Geospatial
  alias RunnersWeb.ContactJSON
  alias RunnersWeb.Endpoint
  alias RunnersWeb.TaskJSON

  require Logger

  def broadcast_posted_task(task) do
    case if(Runners.Schedules.open?(task), do: origin(task)) do
      {lat, lng} ->
        radius = Application.get_env(:runners, :dispatch_radius_meters, 5_000)
        payload = %{task: TaskJSON.data(task)}

        task
        |> nearby_runners(lat, lng, radius)
        |> Enum.each(fn profile ->
          Endpoint.broadcast("task_dispatch:#{profile.user_id}", "task_posted", payload)
        end)

      nil ->
        :ok
    end
  end

  def broadcast_task_updated(task, opts \\ []) do
    # Only the requester and the assigned runner listen on these topics.
    viewer = %Runners.Accounts.User{id: task.requester_id, role: :requester}
    payload = %{task: TaskJSON.data(task, viewer), quiet: Keyword.get(opts, :quiet, false)}
    Endpoint.broadcast("task_tracking:#{task.id}", "task_updated", payload)
    Endpoint.broadcast("task_dispatch:#{task.requester_id}", "task_updated", payload)

    if is_binary(task.runner_id) do
      Endpoint.broadcast("task_dispatch:#{task.runner_id}", "task_updated", payload)
    end

    :ok
  end

  @doc "Tells one person about a counter offer, its answer, or a tip."
  def broadcast_price_event(task, user_id, kind, amount, opts \\ []) do
    viewer = %Runners.Accounts.User{id: user_id, role: :runner}

    payload = %{
      task: TaskJSON.data(task, viewer),
      quiet: false,
      price_event: %{
        kind: kind,
        amount: Decimal.to_string(amount, :normal),
        runner_name: Keyword.get(opts, :runner_name)
      }
    }

    Endpoint.broadcast("task_dispatch:#{user_id}", "task_updated", payload)
    :ok
  end

  def broadcast_chat_message(task, sender, message) do
    payload = %{
      message: ContactJSON.message(message),
      task_id: task.id,
      task_title: task.title,
      sender_name: sender.full_name
    }

    Endpoint.broadcast("task_contact:#{task.id}", "chat_message", payload)

    Endpoint.broadcast(
      "task_dispatch:#{Contact.counterpart_id(task, sender)}",
      "chat_message",
      payload
    )

    :ok
  end

  defp nearby_runners(task, lat, lng, radius) do
    Geospatial.list_nearby_runners(lat, lng, radius)
  rescue
    exception ->
      Logger.error("nearby dispatch failed for task #{task.id}: #{Exception.message(exception)}")
      []
  end

  defp origin(%{pickup_lat: lat, pickup_lng: lng})
       when is_number(lat) and is_number(lng),
       do: {lat, lng}

  defp origin(%{dropoff_lat: lat, dropoff_lng: lng})
       when is_number(lat) and is_number(lng),
       do: {lat, lng}

  defp origin(_task), do: nil
end
