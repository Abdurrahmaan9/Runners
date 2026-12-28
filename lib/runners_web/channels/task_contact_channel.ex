defmodule RunnersWeb.TaskContactChannel do
  @moduledoc """
  Topic `task_contact:<task_id>`.

  Carries chat pushes and WebRTC call signaling between the requester and
  the assigned runner. Signaling is relayed to the other participant only.
  """

  use RunnersWeb, :channel

  alias Runners.Contact
  alias Runners.Tasks
  alias RunnersWeb.Endpoint

  @signal_fields %{
    "call_invite" => [],
    "call_accept" => [],
    "call_decline" => [],
    "call_hangup" => [],
    "call_offer" => ["sdp", "type"],
    "call_answer" => ["sdp", "type"],
    "call_ice" => ["candidate", "sdpMid", "sdpMLineIndex"]
  }

  @events Map.keys(@signal_fields)

  @impl true
  def join("task_contact:" <> task_id, _payload, socket) do
    user = socket.assigns.current_user

    with {:ok, task} <- Tasks.fetch_task(task_id),
         :ok <- Contact.ensure_participant(task, user) do
      {:ok, assign(socket, :task_id, task.id)}
    else
      {:error, :task_not_found} ->
        {:error, %{code: "NOT_FOUND", message: "Task does not exist"}}

      _error ->
        {:error, %{code: "FORBIDDEN", message: "You are not a participant on this task"}}
    end
  end

  @impl true
  def handle_in(event, %{"call_id" => call_id} = payload, socket)
      when event in @events and is_binary(call_id) and byte_size(call_id) in 1..64 do
    user = socket.assigns.current_user

    with {:ok, task} <- Tasks.fetch_task(socket.assigns.task_id),
         :ok <- allowed(event, task, user) do
      signal =
        payload
        |> Map.take(Map.fetch!(@signal_fields, event))
        |> Map.merge(%{"call_id" => call_id, "task_id" => task.id, "from_id" => user.id})

      broadcast_from!(socket, event, signal)

      if event == "call_invite" do
        Endpoint.broadcast(
          "task_dispatch:#{Contact.counterpart_id(task, user)}",
          "incoming_call",
          %{
            call_id: call_id,
            task_id: task.id,
            task_title: task.title,
            caller_name: user.full_name,
            masked_phone: Contact.mask_phone(user.phone_number)
          }
        )
      end

      if event == "call_hangup" do
        Endpoint.broadcast(
          "task_dispatch:#{Contact.counterpart_id(task, user)}",
          "call_ended",
          %{call_id: call_id, task_id: task.id}
        )
      end

      {:reply, :ok, socket}
    else
      _error ->
        {:reply,
         {:error,
          %{
            code: "CONTACT_UNAVAILABLE",
            message: "Calls and chat are available while the errand is underway"
          }}, socket}
    end
  end

  def handle_in(_event, _payload, socket) do
    {:reply, {:error, %{code: "VALIDATION_ERROR", message: "Unknown call signal"}}, socket}
  end

  # Ending a call must still work if the errand finished mid-call.
  defp allowed(event, task, user) when event in ["call_hangup", "call_decline"],
    do: Contact.ensure_participant(task, user)

  defp allowed(_event, task, user), do: Contact.ensure_active(task, user)
end
