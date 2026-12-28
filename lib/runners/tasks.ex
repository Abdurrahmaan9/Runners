defmodule Runners.Tasks do
  @moduledoc """
  Task creation, listing, and lifecycle transitions.
  """

  import Ecto.Query, warn: false

  alias Runners.Accounts.User
  alias Runners.Audit
  alias Runners.Geospatial.Point
  alias Runners.Repo
  alias Runners.Tasks.Media
  alias Runners.Tasks.Status
  alias Runners.Tasks.Task

  @max_pin_attempts 5

  def list_tasks(%User{} = user, opts \\ []) do
    user
    |> task_scope(opts)
    |> maybe_filter_status(opts[:status], user)
    |> order_by([task], desc: task.inserted_at)
    |> Repo.all()
    |> Repo.preload([:requester, :runner])
  end

  def fetch_task(id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Task{} = task <- Repo.get(Task, uuid) do
      {:ok, Repo.preload(task, [:requester, :runner])}
    else
      _ -> {:error, :task_not_found}
    end
  end

  def create_task(%User{} = requester, attrs) do
    with {:ok, attrs} <- put_locations(attrs, ["pickup_location", "dropoff_location"]),
         {:ok, attrs, media} <- Media.take_changes(attrs) do
      %Task{}
      |> Task.changeset(attrs, media)
      |> Ecto.Changeset.put_change(:requester_id, requester.id)
      |> Ecto.Changeset.put_change(:status, :posted)
      |> save_with_media(&Repo.insert/1, media)
      |> preload_parties()
      |> note_task(requester, "task.posted", %{})
    end
  end

  def update_task(%Task{} = task, %User{} = user, attrs) do
    cond do
      task.requester_id != user.id ->
        {:error, :forbidden}

      task.status != :posted ->
        {:error, :invalid_transition}

      true ->
        with {:ok, attrs} <- put_locations(attrs, ["pickup_location", "dropoff_location"]),
             {:ok, attrs, media} <- Media.take_changes(attrs) do
          task
          |> Task.changeset(attrs, media)
          |> save_with_media(&Repo.update/1, media)
          |> preload_parties()
          |> note_task(user, "task.updated", %{})
        end
    end
  end

  def delete_task(%Task{} = task, %User{} = user) do
    cond do
      task.requester_id != user.id ->
        {:error, :forbidden}

      task.status != :posted ->
        {:error, :invalid_transition}

      true ->
        case Repo.delete(task) do
          {:ok, _task} ->
            note_task({:ok, task}, user, "task.deleted", %{})
            :ok

          {:error, changeset} ->
            {:error, changeset}
        end
    end
  end

  @doc """
  First online-style claim wins. A conditional update locks `posted` tasks.
  """
  def accept_task(_task_id, %User{role: :runner, is_verified: verified})
      when verified != true,
      do: {:error, :verification_required}

  def accept_task(task_id, %User{role: :runner} = runner) do
    with {:ok, uuid} <- Ecto.UUID.cast(task_id) do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      query =
        from task in Task,
          where:
            task.id == ^uuid and task.status == :posted and is_nil(task.runner_id) and
              task.requester_id != ^runner.id

      case Repo.update_all(query,
             set: [
               status: :assigned,
               runner_id: runner.id,
               handover_pin: new_pin(),
               handover_attempts: 0,
               updated_at: now
             ]
           ) do
        {1, _} ->
          with {:ok, task} <- fetch_task(uuid) do
            Runners.Recipients.notify(task)
            note_task({:ok, task}, runner, "task.accepted", %{})
          end

        {0, _} ->
          accept_failure(uuid)
      end
    else
      :error -> {:error, :task_not_found}
    end
  end

  def accept_task(_task_id, %User{}), do: {:error, :forbidden}

  def advance_task(%Task{} = task, %User{} = user, new_status, pin \\ nil) do
    with {:ok, new_status} <- parse_status(new_status),
         :ok <- ensure_assigned_runner(task, user),
         :ok <- ensure_runner_advance(new_status),
         :ok <- ensure_transition(task.status, new_status),
         :ok <- ensure_proofs(task, new_status),
         :ok <- ensure_handover(task, new_status, pin) do
      changes =
        if new_status == :completed,
          do: [status: new_status, share_token: nil, share_expires_at: nil],
          else: [status: new_status]

      task
      |> Ecto.Changeset.change(changes)
      |> Repo.update()
      |> preload_parties()
      |> notify_recipient()
      |> note_task(user, "task.advanced", %{"status" => Atom.to_string(new_status)})
    end
  end

  @doc "Whether a replayed status change has already been applied."
  def already_advanced?(%Task{runner_id: id, status: status}, %User{id: id, role: :runner}, to) do
    to in ["runner_arrived", "in_progress", "completed"] and Atom.to_string(status) == to
  end

  def already_advanced?(_task, _user, _to), do: false

  defp notify_recipient({:ok, task} = result) do
    Runners.Recipients.notify(task)
    result
  end

  defp notify_recipient(other), do: other

  @doc "The 4-digit handover code. Only the requester can read it."
  def handover_pin(%Task{requester_id: id} = task, %User{id: id}) do
    if active?(task) do
      task = ensure_pin(task)
      {:ok, %{pin: task.handover_pin, locked: task.handover_attempts >= @max_pin_attempts}}
    else
      {:error, :invalid_transition}
    end
  end

  def handover_pin(_task, _user), do: {:error, :forbidden}

  def reset_handover_pin(%Task{requester_id: id} = task, %User{id: id} = user) do
    if active?(task) do
      task
      |> Ecto.Changeset.change(handover_pin: new_pin(), handover_attempts: 0)
      |> Repo.update()
      |> preload_parties()
      |> note_task(user, "task.pin_reset", %{})
    else
      {:error, :invalid_transition}
    end
  end

  def reset_handover_pin(_task, _user), do: {:error, :forbidden}

  @doc "Stores the runner's photo proof for pickup, a receipt, or drop-off."
  def put_proof(%Task{} = task, %User{} = user, kind, params) do
    with :ok <- ensure_assigned_runner(task, user),
         {:ok, kind} <- Media.parse_proof_kind(kind),
         {:ok, media} <- Media.build(kind, params) do
      # A replay of a proof that was already stored is a no-op.
      if same_proof?(task, kind, media) do
        {:ok, task}
      else
        with :ok <- ensure_proof_stage(task, kind) do
          field = String.to_existing_atom("#{kind}_version")

          task
          |> Ecto.Changeset.change(%{field => media.id})
          |> save_with_media(&Repo.update/1, [{kind, media}])
          |> preload_parties()
          |> note_task(user, "task.proof_added", %{"kind" => Atom.to_string(kind)})
        end
      end
    end
  end

  defp same_proof?(task, kind, media) do
    Repo.exists?(
      from m in Media, where: m.task_id == ^task.id and m.kind == ^kind and m.data == ^media.data
    )
  end

  defp ensure_proof_stage(%Task{status: :runner_arrived}, :proof_pickup), do: :ok

  defp ensure_proof_stage(
         %Task{status: :runner_arrived, task_type: :store_pickup},
         :proof_receipt
       ),
       do: :ok

  defp ensure_proof_stage(%Task{status: :in_progress}, :proof_dropoff), do: :ok
  defp ensure_proof_stage(_task, _kind), do: {:error, :invalid_transition}

  defp ensure_proofs(%Task{} = task, :in_progress) do
    cond do
      is_nil(task.proof_pickup_version) ->
        {:error, :proof_required}

      task.task_type == :store_pickup and is_nil(task.proof_receipt_version) ->
        {:error, :proof_required}

      true ->
        :ok
    end
  end

  defp ensure_proofs(%Task{proof_dropoff_version: nil}, :completed), do: {:error, :proof_required}
  defp ensure_proofs(_task, _status), do: :ok

  defp ensure_handover(%Task{}, :completed, pin) when not is_binary(pin) or pin == "",
    do: {:error, :invalid_handover_pin}

  defp ensure_handover(%Task{} = task, :completed, pin) do
    task = ensure_pin(task)

    # Count the attempt before comparing so parallel guesses can't skip the limit.
    {counted, _} =
      Repo.update_all(
        from(t in Task, where: t.id == ^task.id and t.handover_attempts < @max_pin_attempts),
        inc: [handover_attempts: 1]
      )

    cond do
      counted == 0 ->
        {:error, :handover_locked}

      Plug.Crypto.secure_compare(String.trim(pin), task.handover_pin) ->
        :ok

      true ->
        {:error, :invalid_handover_pin}
    end
  end

  defp ensure_handover(_task, _status, _pin), do: :ok

  defp ensure_pin(%Task{handover_pin: nil} = task) do
    Repo.update_all(from(t in Task, where: t.id == ^task.id and is_nil(t.handover_pin)),
      set: [handover_pin: new_pin()]
    )

    %{task | handover_pin: Repo.get!(Task, task.id).handover_pin}
  end

  defp ensure_pin(task), do: task

  defp new_pin do
    <<n::unsigned-32>> = :crypto.strong_rand_bytes(4)
    n |> rem(10_000) |> Integer.to_string() |> String.pad_leading(4, "0")
  end

  def cancel_task(%Task{} = task, %User{} = user) do
    cond do
      not can_cancel?(task, user) ->
        {:error, :forbidden}

      not Status.valid_transition?(task.status, :cancelled) ->
        {:error, :invalid_transition}

      true ->
        task
        |> Ecto.Changeset.change(status: :cancelled, share_token: nil, share_expires_at: nil)
        |> Repo.update()
        |> preload_parties()
        |> notify_recipient()
        |> note_task(user, "task.cancelled", %{})
    end
  end

  @doc """
  Photos and voice notes are private to the requester, the assigned runner,
  and admins.
  """
  def fetch_media(%Task{} = task, %User{} = user, kind) do
    with {:ok, kind} <- Media.parse_kind(kind) do
      cond do
        user.role != :admin and not participant?(task, user) ->
          {:error, :forbidden}

        true ->
          case Repo.get_by(Media, task_id: task.id, kind: kind) do
            %Media{} = media -> {:ok, media}
            nil -> {:error, :not_found}
          end
      end
    end
  end

  def participant?(%Task{requester_id: id}, %User{id: id}), do: true
  def participant?(%Task{runner_id: id}, %User{id: id}) when not is_nil(id), do: true
  def participant?(_task, _user), do: false

  def active?(%Task{status: status, runner_id: runner_id}) do
    not is_nil(runner_id) and status in [:assigned, :runner_arrived, :in_progress]
  end

  defp save_with_media(changeset, write, []), do: write.(changeset)

  defp save_with_media(changeset, write, media) do
    Repo.transaction(fn ->
      case write.(changeset) do
        {:ok, task} ->
          Enum.each(media, fn {kind, item} ->
            Repo.delete_all(from m in Media, where: m.task_id == ^task.id and m.kind == ^kind)
            if item, do: Repo.insert!(%{item | task_id: task.id})
          end)

          task

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end)
  end

  def visible?(%Task{}, %User{role: :admin}), do: true
  def visible?(%Task{requester_id: id}, %User{id: id}), do: true
  def visible?(%Task{runner_id: id}, %User{id: id}) when not is_nil(id), do: true
  def visible?(%Task{status: :posted}, %User{role: :runner}), do: true
  def visible?(_task, _user), do: false

  defp task_scope(%User{role: :admin}, _opts), do: Task

  defp task_scope(%User{role: :requester, id: id}, _opts) do
    from task in Task, where: task.requester_id == ^id
  end

  defp task_scope(%User{role: :runner, id: id}, opts) do
    if opts[:status] == :posted do
      from task in Task,
        where: task.status == :posted and task.requester_id != ^id
    else
      from task in Task,
        where: task.runner_id == ^id or task.requester_id == ^id
    end
  end

  defp maybe_filter_status(query, nil, _user), do: query
  defp maybe_filter_status(query, :posted, %User{role: :runner}), do: query

  defp maybe_filter_status(query, status, _user) when is_atom(status) do
    from task in query, where: task.status == ^status
  end

  defp accept_failure(uuid) do
    case Repo.get(Task, uuid) do
      nil -> {:error, :task_not_found}
      %Task{status: :posted} -> {:error, :conflict}
      %Task{} -> {:error, :invalid_transition}
    end
  end

  defp parse_status(status) do
    case Status.parse(status) do
      {:ok, parsed} -> {:ok, parsed}
      :error -> {:error, :invalid_transition}
    end
  end

  defp ensure_assigned_runner(%Task{runner_id: runner_id}, %User{id: runner_id, role: :runner}),
    do: :ok

  defp ensure_assigned_runner(_task, _user), do: {:error, :forbidden}

  defp ensure_runner_advance(status) when status in [:runner_arrived, :in_progress, :completed],
    do: :ok

  defp ensure_runner_advance(_status), do: {:error, :invalid_transition}

  defp ensure_transition(from, to) do
    if Status.valid_transition?(from, to), do: :ok, else: {:error, :invalid_transition}
  end

  defp can_cancel?(%Task{}, %User{role: :admin}), do: true
  defp can_cancel?(%Task{requester_id: id}, %User{id: id}), do: true

  defp can_cancel?(%Task{runner_id: id}, %User{id: id, role: :runner}) when not is_nil(id),
    do: true

  defp can_cancel?(_task, _user), do: false

  defp put_locations(attrs, keys) do
    attrs = stringify_keys(attrs)

    Enum.reduce_while(keys, {:ok, attrs}, fn key, {:ok, attrs} ->
      if Map.has_key?(attrs, key) do
        case Point.parse(Map.get(attrs, key)) do
          {:ok, point} -> {:cont, {:ok, put_coordinate_fields(attrs, key, point)}}
          {:error, reason} -> {:halt, {:error, reason}}
        end
      else
        {:cont, {:ok, attrs}}
      end
    end)
  end

  defp put_coordinate_fields(attrs, "pickup_location", nil) do
    attrs
    |> Map.delete("pickup_location")
    |> Map.put("pickup_lat", nil)
    |> Map.put("pickup_lng", nil)
  end

  defp put_coordinate_fields(attrs, "pickup_location", point) do
    attrs
    |> Map.delete("pickup_location")
    |> Map.put("pickup_lat", point.lat)
    |> Map.put("pickup_lng", point.lng)
  end

  defp put_coordinate_fields(attrs, "dropoff_location", nil) do
    attrs
    |> Map.delete("dropoff_location")
    |> Map.put("dropoff_lat", nil)
    |> Map.put("dropoff_lng", nil)
  end

  defp put_coordinate_fields(attrs, "dropoff_location", point) do
    attrs
    |> Map.delete("dropoff_location")
    |> Map.put("dropoff_lat", point.lat)
    |> Map.put("dropoff_lng", point.lng)
  end

  defp stringify_keys(attrs) when is_map(attrs) do
    Map.new(attrs, fn
      {key, value} when is_atom(key) -> {Atom.to_string(key), value}
      {key, value} -> {key, value}
    end)
  end

  defp preload_parties({:ok, task}), do: {:ok, Repo.preload(task, [:requester, :runner])}
  defp preload_parties(other), do: other

  defp note_task({:ok, task}, user, action, metadata) do
    Audit.record!(
      user,
      action,
      Map.merge(%{"name" => user.full_name, "title" => task.title}, metadata),
      subject_type: "task",
      subject_id: task.id
    )

    {:ok, task}
  end

  defp note_task(other, _user, _action, _metadata), do: other
end
