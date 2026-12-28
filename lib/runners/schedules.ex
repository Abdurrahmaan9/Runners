defmodule Runners.Schedules do
  @moduledoc """
  Scheduled and repeating errands.

  A scheduled errand reaches runners `lead_seconds/0` before its time. A
  repeating errand creates each occurrence when that window opens.
  """

  import Ecto.Query, warn: false

  alias Runners.Accounts.User
  alias Runners.Repo
  alias Runners.Schedules.Schedule
  alias Runners.Tasks.Media
  alias Runners.Tasks.Task

  @lead_seconds 2 * 3600
  # Occurrences missed by more than this, for example during downtime, are skipped.
  @grace_seconds 3600
  @max_per_user 20

  def lead_seconds, do: @lead_seconds

  @doc "Whether runners can see and accept this errand yet."
  def open?(%Task{scheduled_for: nil}), do: true

  def open?(%Task{scheduled_for: at}),
    do: DateTime.compare(at, horizon(now())) != :gt

  def horizon(%DateTime{} = now), do: DateTime.add(now, @lead_seconds)

  def list(%User{id: id}) do
    from(s in Schedule,
      where: s.requester_id == ^id,
      order_by: [asc: s.next_at],
      select:
        struct(s, [:id, :requester_id, :frequency, :starts_at, :next_at, :active, :template])
    )
    |> Repo.all()
  end

  def fetch(%User{id: user_id}, id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Schedule{} = schedule <- Repo.get_by(Schedule, id: uuid, requester_id: user_id) do
      {:ok, schedule}
    else
      _ -> {:error, :not_found}
    end
  end

  def set_active(%User{} = user, id, active) when is_boolean(active) do
    with {:ok, schedule} <- fetch(user, id) do
      now = now()

      next_at =
        if active and DateTime.compare(schedule.next_at, now) != :gt,
          do: Schedule.following(schedule.frequency, schedule.starts_at, now),
          else: schedule.next_at

      schedule |> Ecto.Changeset.change(active: active, next_at: next_at) |> Repo.update()
    end
  end

  def set_active(_user, _id, _active), do: {:error, :invalid_repeat}

  def delete(%User{} = user, id) do
    with {:ok, schedule} <- fetch(user, id),
         {:ok, _} <- Repo.delete(schedule) do
      :ok
    end
  end

  @doc "Starts a repeating series from the errand that was just created."
  def start(%Task{} = task, frequency) do
    count =
      Repo.aggregate(from(s in Schedule, where: s.requester_id == ^task.requester_id), :count)

    if count >= @max_per_user do
      {:error, :too_many_schedules}
    else
      starts_at = task.scheduled_for || now()

      media =
        from(m in Media, where: m.task_id == ^task.id) |> Repo.all() |> Map.new(&{&1.kind, &1})

      voice = media[:voice_note]

      schedule =
        Repo.insert!(%Schedule{
          requester_id: task.requester_id,
          frequency: frequency,
          starts_at: starts_at,
          next_at: Schedule.following(frequency, starts_at, starts_at),
          template: template(task),
          dropoff_photo: media[:dropoff_photo] && media[:dropoff_photo].data,
          voice_note: voice && voice.data,
          voice_note_seconds: voice && voice.duration_seconds
        })

      task
      |> Ecto.Changeset.change(schedule_id: schedule.id, scheduled_for: starts_at)
      |> Repo.update()
    end
  end

  defp template(task) do
    for field <- Task.template_fields(),
        value = Map.get(task, field),
        not is_nil(value),
        into: %{} do
      {Atom.to_string(field), encode(value)}
    end
  end

  defp encode(%Decimal{} = value), do: Decimal.to_string(value, :normal)
  defp encode(value) when is_boolean(value), do: value
  defp encode(value) when is_atom(value), do: Atom.to_string(value)
  defp encode(value), do: value

  @doc """
  Creates due repeats and returns the scheduled errands that should now be
  offered to runners.
  """
  def tick(now \\ now()) do
    create_due(now)
    release(now)
  end

  defp create_due(now) do
    horizon = horizon(now)

    from(s in Schedule, where: s.active and s.next_at <= ^horizon, select: s.id)
    |> Repo.all()
    |> Enum.each(&create_occurrence(&1, now))
  end

  defp create_occurrence(id, now) do
    Repo.transaction(fn ->
      schedule =
        Repo.one(
          from s in Schedule,
            where: s.id == ^id and s.active and s.next_at <= ^horizon(now),
            lock: "FOR UPDATE SKIP LOCKED"
        )

      if schedule do
        at = schedule.next_at
        requester = Repo.get(User, schedule.requester_id)

        due? = requester && !requester.blocked && DateTime.diff(now, at) <= @grace_seconds
        active = if due?, do: insert_occurrence(schedule, at, requester) == :ok, else: true
        after_at = if DateTime.compare(at, now) == :gt, do: at, else: now
        next_at = Schedule.following(schedule.frequency, schedule.starts_at, after_at)

        schedule
        |> Ecto.Changeset.change(next_at: next_at, active: active)
        |> Repo.update!()
      end
    end)
  end

  defp insert_occurrence(schedule, at, requester) do
    if Repo.exists?(
         from t in Task, where: t.schedule_id == ^schedule.id and t.scheduled_for == ^at
       ) do
      :ok
    else
      do_insert_occurrence(schedule, at, requester)
    end
  end

  defp do_insert_occurrence(schedule, at, requester) do
    media =
      [
        {:dropoff_photo, schedule.dropoff_photo, %{}},
        {:voice_note, schedule.voice_note, %{"duration_seconds" => schedule.voice_note_seconds}}
      ]
      |> Enum.flat_map(fn
        {_kind, nil, _extra} ->
          []

        {kind, data, extra} ->
          case Media.build(kind, Map.put(extra, "data", Base.encode64(data))) do
            {:ok, item} -> [{kind, item}]
            {:error, _} -> []
          end
      end)

    changeset =
      %Task{}
      |> Task.changeset(schedule.template, media,
        repeat: true,
        business: User.business?(requester)
      )
      |> Ecto.Changeset.put_change(:requester_id, schedule.requester_id)
      |> Ecto.Changeset.put_change(:status, :posted)
      |> Ecto.Changeset.put_change(:schedule_id, schedule.id)
      |> Ecto.Changeset.put_change(:scheduled_for, at)

    if changeset.valid? do
      task = Repo.insert!(changeset)
      Enum.each(media, fn {_kind, item} -> Repo.insert!(%{item | task_id: task.id}) end)
      :ok
    else
      # The series is paused when it can no longer produce valid errands.
      :error
    end
  end

  defp release(now) do
    {_count, ids} =
      from(t in Task,
        where:
          t.status == :posted and not is_nil(t.scheduled_for) and is_nil(t.dispatched_at) and
            t.scheduled_for <= ^horizon(now),
        select: t.id
      )
      |> Repo.update_all(set: [dispatched_at: now])

    from(t in Task, where: t.id in ^ids, preload: [:requester, :runner]) |> Repo.all()
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
