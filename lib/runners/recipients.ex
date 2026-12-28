defmodule Runners.Recipients do
  @moduledoc """
  SMS and WhatsApp status updates for the person receiving an errand.
  """

  import Ecto.Query, warn: false

  alias Runners.Accounts.User
  alias Runners.Messaging
  alias Runners.Recipients.Update
  alias Runners.Repo
  alias Runners.Tasks.Task

  require Logger

  @notified [:assigned, :runner_arrived, :in_progress, :completed, :cancelled]
  @max_attempts 3

  @doc "Queues the update for the task's current status. Each status is sent once."
  def notify(%Task{recipient_phone: phone, status: status} = task)
      when is_binary(phone) and status in @notified do
    # A cancellation only matters to a recipient who heard about the errand.
    if status == :cancelled and not notified?(task.id) do
      :ok
    else
      channel = task.recipient_channel || :sms
      state = if Messaging.configured?(channel), do: :queued, else: :manual
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      id = Ecto.UUID.generate()

      {inserted, _} =
        Repo.insert_all(
          Update,
          [
            %{
              id: id,
              task_id: task.id,
              task_status: status,
              channel: channel,
              state: state,
              attempts: 0,
              inserted_at: now,
              updated_at: now
            }
          ],
          on_conflict: :nothing,
          conflict_target: [:task_id, :task_status]
        )

      if inserted == 1 and state == :queued, do: dispatch(id)
      :ok
    end
  end

  def notify(%Task{}), do: :ok

  defp notified?(task_id), do: Repo.exists?(from u in Update, where: u.task_id == ^task_id)

  defp dispatch(id) do
    if Application.get_env(:runners, :messaging_async, true) do
      Elixir.Task.Supervisor.start_child(Runners.TaskSupervisor, fn -> deliver(id) end)
    else
      deliver(id)
    end
  end

  @doc false
  def deliver(id) do
    with %Update{state: :queued} = update <- Repo.get(Update, id),
         %Task{recipient_phone: phone} = task when is_binary(phone) <-
           Repo.get(Task, update.task_id) do
      task = Repo.preload(task, [:requester, :runner])
      body = message(task, update.task_status)
      attempt(update, phone, body)
    end
  end

  defp attempt(update, phone, body) do
    attempts = update.attempts + 1
    result = Messaging.send_message(update.channel, phone, body)

    case result do
      :ok ->
        finish(update, :sent, attempts, nil)

      {:error, reason} when attempts < @max_attempts ->
        if retryable?(reason) do
          Process.sleep(Application.get_env(:runners, :messaging_retry_ms, 5_000) * attempts)
          attempt(%{update | attempts: attempts}, phone, body)
        else
          fail(update, attempts, reason)
        end

      {:error, reason} ->
        fail(update, attempts, reason)
    end
  end

  defp retryable?({:http, status}), do: status >= 500 or status == 429
  defp retryable?(reason) when reason in [:rejected, :not_configured], do: false
  defp retryable?(_reason), do: true

  defp fail(update, attempts, reason) do
    Logger.warning("recipient update #{update.id} failed: #{inspect(reason)}")
    finish(update, :failed, attempts, reason |> inspect() |> String.slice(0, 200))
  end

  defp finish(update, state, attempts, error) do
    Repo.update_all(from(u in Update, where: u.id == ^update.id),
      set: [
        state: state,
        attempts: attempts,
        error: error,
        updated_at: DateTime.utc_now() |> DateTime.truncate(:second)
      ]
    )

    :ok
  end

  @doc "The text sent to the recipient for a status."
  def message(%Task{} = task, status) do
    runner = first_name(task.runner) || "A runner"
    sender = first_name(task.requester) || "Someone"
    title = String.slice(task.title, 0, 60)
    link = link(task)

    case {task.task_type, status} do
      {:queue_sitting, :runner_arrived} ->
        "Runner: #{runner} has arrived for \"#{title}\". Follow it here: #{link}"

      {:queue_sitting, :in_progress} ->
        "Runner: #{runner} is waiting in the queue for \"#{title}\". " <>
          "Give code #{task.handover_pin} when you take over. Follow it here: #{link}"

      {:queue_sitting, :completed} ->
        "Runner: \"#{title}\" is done."

      {:top_up, :runner_arrived} ->
        "Runner: #{runner} is at the top-up point for \"#{title}\". Follow it here: #{link}"

      {:top_up, :in_progress} ->
        "Runner: #{runner} bought the top-up for \"#{title}\". Follow it here: #{link}"

      {:top_up, :completed} ->
        "Runner: \"#{title}\" is done."

      _ ->
        default_message(task, status, runner, sender, title, link)
    end
  end

  defp default_message(task, status, runner, sender, title, link) do
    case status do
      :assigned ->
        "Runner: #{runner} accepted \"#{title}\" from #{sender}. Follow it here: #{link}"

      :runner_arrived ->
        "Runner: #{runner} has arrived at pickup for \"#{title}\". Follow it here: #{link}"

      :in_progress ->
        "Runner: #{runner} is on the way with \"#{title}\". " <>
          "Give code #{task.handover_pin} only when you receive it. Follow it here: #{link}"

      :completed ->
        "Runner: \"#{title}\" has been delivered."

      :cancelled ->
        "Runner: \"#{title}\" was cancelled."
    end
  end

  def link(%Task{recipient_token: token}), do: "#{public_url()}/track/#{token}"

  defp first_name(%User{full_name: name}) when is_binary(name),
    do: name |> String.split(" ", trim: true) |> List.first()

  defp first_name(_user), do: nil

  defp public_url do
    case Application.get_env(:runners, :public_url) do
      url when is_binary(url) and url != "" -> String.trim_trailing(url, "/")
      _ -> RunnersWeb.Endpoint.url()
    end
  end

  @doc "Recipient details, for the requester only."
  def details(%Task{requester_id: id} = task, %User{id: id}) do
    updates =
      from(u in Update, where: u.task_id == ^task.id, order_by: [desc: u.inserted_at])
      |> Repo.all()

    {:ok, %{task: task, updates: updates}}
  end

  def details(_task, _user), do: {:error, :forbidden}

  def set(%Task{requester_id: id} = task, %User{id: id}, attrs) do
    if task.status in [:completed, :cancelled] do
      {:error, :invalid_transition}
    else
      with {:ok, updated} <- task |> Task.recipient_changeset(attrs) |> Repo.update() do
        if updated.recipient_phone != task.recipient_phone do
          Repo.delete_all(from u in Update, where: u.task_id == ^task.id)
        end

        notify(updated)
        {:ok, updated}
      end
    end
  end

  def set(_task, _user, _attrs), do: {:error, :forbidden}
end
