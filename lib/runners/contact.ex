defmodule Runners.Contact do
  @moduledoc """
  Private contact between a task's requester and runner.

  Neither side ever receives the other's real phone number. Chat is stored
  here, and calls are carried in-app over WebRTC.
  """

  import Ecto.Query, warn: false

  alias Runners.Accounts.User
  alias Runners.Repo
  alias Runners.Tasks
  alias Runners.Tasks.Message
  alias Runners.Tasks.Task

  def ensure_participant(%Task{} = task, %User{} = user) do
    cond do
      not Tasks.participant?(task, user) -> {:error, :forbidden}
      is_nil(task.runner_id) -> {:error, :contact_unavailable}
      true -> :ok
    end
  end

  def ensure_active(%Task{} = task, %User{} = user) do
    with :ok <- ensure_participant(task, user) do
      if Tasks.active?(task), do: :ok, else: {:error, :contact_unavailable}
    end
  end

  def counterpart(%Task{requester_id: id} = task, %User{id: id}), do: task.runner
  def counterpart(%Task{} = task, %User{}), do: task.requester

  def counterpart_id(%Task{requester_id: id} = task, %User{id: id}), do: task.runner_id
  def counterpart_id(%Task{} = task, %User{}), do: task.requester_id

  def details(%Task{} = task, %User{} = user) do
    with :ok <- ensure_participant(task, user) do
      other = counterpart(task, user)

      {:ok,
       %{
         task_id: task.id,
         user_id: other.id,
         full_name: other.full_name,
         masked_phone: mask_phone(other.phone_number),
         available: Tasks.active?(task),
         ice_servers: ice_servers()
       }}
    end
  end

  def mask_phone(phone) when is_binary(phone) do
    prefix = if String.starts_with?(phone, "+260"), do: "+260", else: "+"
    "#{prefix} •• ••• ••#{String.slice(phone, -2, 2)}"
  end

  def mask_phone(_phone), do: "••••••••"

  def list_messages(%Task{} = task, %User{} = user) do
    with :ok <- ensure_participant(task, user) do
      messages =
        from(m in Message,
          where: m.task_id == ^task.id,
          order_by: [desc: m.inserted_at],
          limit: 200
        )
        |> Repo.all()
        |> Enum.reverse()

      {:ok, messages}
    end
  end

  def send_message(%Task{} = task, %User{} = user, attrs) do
    with :ok <- ensure_active(task, user) do
      %Message{task_id: task.id, sender_id: user.id}
      |> Message.changeset(attrs)
      |> Repo.insert()
    end
  end

  def ice_servers do
    stun = %{"urls" => "stun:stun.l.google.com:19302"}

    case Application.get_env(:runners, :turn_server) do
      %{url: url, username: username, credential: credential}
      when is_binary(url) and url != "" ->
        [stun, %{"urls" => url, "username" => username, "credential" => credential}]

      _ ->
        [stun]
    end
  end
end
