defmodule Runners.Tasks do
  @moduledoc """
  Task creation, listing, and lifecycle transitions.
  """

  import Ecto.Query, warn: false

  alias Runners.Accounts.User
  alias Runners.Audit
  alias Runners.Geospatial.Point
  alias Runners.Pricing
  alias Runners.Repo
  alias Runners.Schedules
  alias Runners.Schedules.Schedule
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
    |> Pricing.load_offers()
    |> prefer_group(user, opts[:status])
  end

  # Errands that ask for this runner's group come first.
  defp prefer_group(tasks, %User{role: :runner, runner_kind: kind}, :posted)
       when kind in [:student, :community],
       do: Enum.sort_by(tasks, &(&1.preferred_runner_kind != kind))

  defp prefer_group(tasks, _user, _status), do: tasks

  def fetch_task(id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Task{} = task <- Repo.get(Task, uuid) do
      {:ok, task |> Repo.preload([:requester, :runner]) |> Pricing.load_offers()}
    else
      _ -> {:error, :task_not_found}
    end
  end

  def create_task(%User{} = requester, attrs) do
    with {:ok, attrs} <- put_locations(attrs, ["pickup_location", "dropoff_location"]),
         {:ok, attrs, media} <- Media.take_changes(attrs),
         {:ok, repeat} <- parse_repeat(attrs["repeat"]) do
      changeset =
        %Task{}
        |> Task.changeset(attrs, media, business: User.business?(requester))
        |> Ecto.Changeset.put_change(:requester_id, requester.id)
        |> Ecto.Changeset.put_change(:status, :posted)
        |> mark_dispatched()

      result =
        if repeat do
          Repo.transaction(fn ->
            with {:ok, task} <- save_with_media(changeset, &Repo.insert/1, media),
                 {:ok, task} <- Schedules.start(task, repeat) do
              task |> mark_dispatched_now() |> Repo.update!()
            else
              {:error, reason} -> Repo.rollback(reason)
            end
          end)
        else
          save_with_media(changeset, &Repo.insert/1, media)
        end

      result
      |> price_error()
      |> preload_parties()
      |> note_task(requester, "task.posted", %{})
    end
  end

  defp parse_repeat(nil), do: {:ok, nil}
  defp parse_repeat(""), do: {:ok, nil}
  defp parse_repeat(value), do: Schedule.parse_frequency(value)

  defp mark_dispatched(changeset) do
    task = Ecto.Changeset.apply_changes(changeset)

    if task.scheduled_for && Schedules.open?(task),
      do: Ecto.Changeset.put_change(changeset, :dispatched_at, now()),
      else: Ecto.Changeset.put_change(changeset, :dispatched_at, nil)
  end

  defp mark_dispatched_now(%Task{dispatched_at: nil} = task) do
    if Schedules.open?(task),
      do: Ecto.Changeset.change(task, dispatched_at: now()),
      else: Ecto.Changeset.change(task)
  end

  defp mark_dispatched_now(task), do: Ecto.Changeset.change(task)

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  def update_task(%Task{} = task, %User{} = user, attrs) do
    cond do
      task.requester_id != user.id ->
        {:error, :forbidden}

      task.status != :posted ->
        {:error, :invalid_transition}

      true ->
        with {:ok, attrs} <- put_locations(attrs, ["pickup_location", "dropoff_location"]),
             {:ok, attrs, media} <- Media.take_changes(attrs) do
          changeset =
            task |> Task.changeset(attrs, media, business: User.business?(user)) |> reschedule()

          Repo.transaction(fn ->
            status =
              Repo.one(
                from t in Task, where: t.id == ^task.id, select: t.status, lock: "FOR UPDATE"
              )

            if status != :posted, do: Repo.rollback(:invalid_transition)

            case changeset |> Repo.update() |> drop_stale_offers(changeset) do
              {:ok, updated} ->
                store_media(updated, media)
                updated

              {:error, reason} ->
                Repo.rollback(reason)
            end
          end)
          |> price_error()
          |> preload_parties()
          |> note_task(user, "task.updated", %{})
        end
    end
  end

  defp price_error({:error, %Ecto.Changeset{} = changeset} = error) do
    if Pricing.price_changed?(changeset), do: {:error, :price_changed}, else: error
  end

  defp price_error(other), do: other

  # Counter offers were made on the old terms.
  defp drop_stale_offers({:ok, task} = result, changeset) do
    terms = [
      :estimated_cost,
      :pricing_mode,
      :fixed_price,
      :task_type,
      :pickup_lat,
      :pickup_lng,
      :dropoff_lat,
      :dropoff_lng,
      :scheduled_for
    ]

    if Enum.any?(terms, &Map.has_key?(changeset.changes, &1)), do: Pricing.close_offers(task.id)
    result
  end

  defp drop_stale_offers(other, _changeset), do: other

  @doc "The fixed price for an errand that hasn't been posted yet."
  def quote_price(attrs, user \\ nil) do
    with {:ok, attrs} <- put_locations(attrs, ["pickup_location", "dropoff_location"]) do
      attrs =
        attrs
        |> Map.take(~w(task_type pickup_lat pickup_lng dropoff_lat dropoff_lng
                       max_wait_minutes item_kind return_signed queue_place))
        |> Map.put("pricing_mode", "fixed")

      business = match?(%User{}, user) and User.business?(user)
      changeset = Task.changeset(%Task{}, attrs, [], business: business)
      task = Ecto.Changeset.apply_changes(changeset)

      case Pricing.price_for(task, business: business) do
        nil -> {:error, :invalid_price}
        quoted -> {:ok, quoted}
      end
    end
  end

  def counter_offer(%Task{} = task, %User{} = user, amount) do
    with {:ok, offer} <- Pricing.counter(task, user, amount),
         {:ok, task} <- fetch_task(task.id) do
      note_task({:ok, task}, user, "task.counter_offer", %{
        "amount" => Pricing.whole(offer.amount)
      })

      {:ok, task, offer}
    end
  end

  def drop_offer(%Task{} = task, %User{} = user, offer_id) do
    with {:ok, offer} <- Pricing.drop_offer(task, user, offer_id),
         {:ok, task} <- fetch_task(task.id) do
      {:ok, task, offer}
    end
  end

  def accept_offer(%Task{} = task, %User{} = user, offer_id, seen) do
    with {:ok, task} <- Pricing.accept_offer(task, user, offer_id, seen, new_pin()),
         {:ok, task} <- fetch_task(task.id) do
      Runners.Recipients.notify(task)

      note_task({:ok, task}, user, "task.offer_accepted", %{
        "amount" => Pricing.whole(task.estimated_cost)
      })
    end
  end

  def tip(%Task{} = task, %User{} = user, amount) do
    with :ok <- Pricing.tip(task, user, amount),
         {:ok, task} <- fetch_task(task.id) do
      note_task({:ok, task}, user, "task.tipped", %{"amount" => Pricing.whole(task.tip_amount)})
    end
  end

  defp reschedule(%{changes: %{scheduled_for: nil}, data: %{schedule_id: id}} = changeset)
       when is_binary(id),
       do:
         Ecto.Changeset.add_error(changeset, :scheduled_for, "is required for a repeating errand")

  # The schedule worker offers it to runners once the new time is near.
  defp reschedule(%{changes: %{scheduled_for: _}} = changeset),
    do: Ecto.Changeset.put_change(changeset, :dispatched_at, nil)

  defp reschedule(changeset), do: changeset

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
  def accept_task(task_id, user, seen \\ nil)

  def accept_task(_task_id, %User{role: :runner, is_verified: verified}, _seen)
      when verified != true,
      do: {:error, :verification_required}

  def accept_task(task_id, %User{role: :runner} = runner, seen) do
    with {:ok, uuid} <- Ecto.UUID.cast(task_id),
         {:ok, seen} <- seen_price(seen) do
      now = now()
      horizon = Schedules.horizon(now)

      query =
        from task in Task,
          where:
            task.id == ^uuid and task.status == :posted and is_nil(task.runner_id) and
              task.requester_id != ^runner.id and
              (is_nil(task.scheduled_for) or task.scheduled_for <= ^horizon)

      query = if seen, do: where(query, [task], task.estimated_cost == ^seen), else: query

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
          Pricing.close_offers(uuid)

          with {:ok, task} <- fetch_task(uuid) do
            Runners.Recipients.notify(task)
            note_task({:ok, task}, runner, "task.accepted", %{})
          end

        {0, _} ->
          accept_failure(uuid, seen)
      end
    else
      :error -> {:error, :task_not_found}
      error -> error
    end
  end

  def accept_task(_task_id, %User{}, _seen), do: {:error, :forbidden}

  # Older errands can be priced at zero.
  defp seen_price(seen) when seen in [nil, ""], do: {:ok, nil}

  defp seen_price(seen) do
    case Pricing.parse(seen) do
      {:ok, price} ->
        {:ok, price}

      {:error, _} ->
        if seen in [0, "0", "0.00"], do: {:ok, Decimal.new(0)}, else: {:error, :invalid_price}
    end
  end

  def advance_task(%Task{} = task, %User{} = user, new_status, pin \\ nil) do
    with {:ok, new_status} <- parse_status(new_status),
         :ok <- ensure_assigned_runner(task, user),
         :ok <- ensure_runner_advance(new_status),
         :ok <- ensure_transition(task.status, new_status),
         :ok <- ensure_proofs(task, new_status),
         :ok <- ensure_handover(task, new_status, pin) do
      changes =
        if new_status == :completed,
          do: [status: new_status, share_token: nil, share_expires_at: nil, completed_at: now()],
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
    Runners.Growth.reward_referrals(task)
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
        with :ok <- ensure_proof_stage(task, kind),
             {:ok, details} <- proof_details(task, kind, params) do
          field = String.to_existing_atom("#{kind}_version")

          task
          |> Ecto.Changeset.change(Map.put(details, field, media.id))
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

  defp proof_details(%Task{task_type: :store_pickup} = task, :proof_receipt, params) do
    case {params["amount_spent"], task.budget_cap} do
      {blank, nil} when blank in [nil, ""] ->
        {:ok, %{amount_spent: nil}}

      {value, cap} ->
        with {:ok, spent} <- parse_amount(value) do
          if cap && Decimal.compare(spent, cap) == :gt,
            do: {:error, :over_budget},
            else: {:ok, %{amount_spent: spent}}
        end
    end
  end

  defp proof_details(%Task{task_type: :top_up}, :proof_receipt, params) do
    case params["topup_reference"] do
      nil ->
        {:ok, %{topup_reference: nil}}

      value when is_binary(value) ->
        value = String.trim(value)

        cond do
          value == "" -> {:ok, %{topup_reference: nil}}
          String.length(value) > 80 -> {:error, :invalid_reference}
          true -> {:ok, %{topup_reference: value}}
        end

      _ ->
        {:error, :invalid_reference}
    end
  end

  defp proof_details(_task, _kind, _params), do: {:ok, %{}}

  defp parse_amount(value) when is_binary(value) or is_number(value) do
    with {:ok, amount} <- Decimal.cast(value),
         false <- Decimal.nan?(amount) or Decimal.inf?(amount),
         true <- Decimal.gt?(amount, 0) and Decimal.compare(amount, 10_000_000) != :gt,
         amount = Decimal.round(amount, 2),
         true <- Decimal.gt?(amount, 0) do
      {:ok, amount}
    else
      _ -> {:error, :invalid_amount}
    end
  end

  defp parse_amount(_value), do: {:error, :invalid_amount}

  @doc "Records how many people are ahead of the runner in a queue."
  def update_queue(%Task{} = task, %User{} = user, ahead) do
    with :ok <- ensure_assigned_runner(task, user) do
      cond do
        task.task_type != :queue_sitting or task.status not in [:runner_arrived, :in_progress] ->
          {:error, :invalid_transition}

        not (is_integer(ahead) and ahead >= 0 and ahead <= 1000) ->
          {:error, :invalid_queue}

        true ->
          task
          |> Ecto.Changeset.change(queue_ahead: ahead, queue_updated_at: now())
          |> Repo.update()
          |> preload_parties()
      end
    end
  end

  defp proofs_for(:top_up, :in_progress), do: [:proof_receipt]
  defp proofs_for(:store_pickup, :in_progress), do: [:proof_pickup, :proof_receipt]
  defp proofs_for(_type, :in_progress), do: [:proof_pickup]
  defp proofs_for(type, :completed) when type in [:top_up, :queue_sitting], do: []
  defp proofs_for(_type, :completed), do: [:proof_dropoff]
  defp proofs_for(_type, _status), do: []

  defp ensure_proof_stage(%Task{status: :runner_arrived, task_type: type}, kind) do
    if kind in proofs_for(type, :in_progress), do: :ok, else: {:error, :invalid_transition}
  end

  defp ensure_proof_stage(%Task{status: :in_progress, task_type: type}, kind) do
    if kind in proofs_for(type, :completed), do: :ok, else: {:error, :invalid_transition}
  end

  defp ensure_proof_stage(_task, _kind), do: {:error, :invalid_transition}

  defp ensure_proofs(%Task{} = task, status) do
    missing? =
      task.task_type
      |> proofs_for(status)
      |> Enum.any?(&is_nil(Map.fetch!(task, :"#{&1}_version")))

    if missing?, do: {:error, :proof_required}, else: :ok
  end

  # Top-ups are bought remotely, so the receipt stands in for a handover.
  defp ensure_handover(%Task{task_type: :top_up}, :completed, _pin), do: :ok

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
        |> tap(fn
          {:ok, cancelled} -> Pricing.close_offers(cancelled.id)
          _ -> :ok
        end)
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
          store_media(task, media)
          task

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end)
  end

  defp store_media(task, media) do
    Enum.each(media, fn {kind, item} ->
      Repo.delete_all(from m in Media, where: m.task_id == ^task.id and m.kind == ^kind)
      if item, do: Repo.insert!(%{item | task_id: task.id})
    end)
  end

  def visible?(%Task{}, %User{role: :admin}), do: true
  def visible?(%Task{requester_id: id}, %User{id: id}), do: true
  def visible?(%Task{runner_id: id}, %User{id: id}) when not is_nil(id), do: true
  def visible?(%Task{status: :posted} = task, %User{role: :runner}), do: Schedules.open?(task)
  def visible?(_task, _user), do: false

  defp task_scope(%User{role: :admin}, _opts), do: Task

  defp task_scope(%User{role: :requester, id: id}, _opts) do
    from task in Task, where: task.requester_id == ^id
  end

  defp task_scope(%User{role: :runner, id: id}, opts) do
    if opts[:status] == :posted do
      horizon = Schedules.horizon(now())

      from task in Task,
        where:
          task.status == :posted and task.requester_id != ^id and
            (is_nil(task.scheduled_for) or task.scheduled_for <= ^horizon)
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

  defp accept_failure(uuid, seen) do
    case Repo.get(Task, uuid) do
      nil ->
        {:error, :task_not_found}

      %Task{status: :posted} = task ->
        cond do
          not Schedules.open?(task) -> {:error, :not_open_yet}
          seen && not Decimal.equal?(seen, task.estimated_cost) -> {:error, :price_changed}
          true -> {:error, :conflict}
        end

      %Task{} ->
        {:error, :invalid_transition}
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

  defp preload_parties({:ok, task}),
    do: {:ok, task |> Repo.preload([:requester, :runner]) |> Pricing.load_offers()}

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
