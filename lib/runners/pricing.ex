defmodule Runners.Pricing do
  @moduledoc """
  Upfront errand prices, counter offers, and tips.

  The fixed price is a base for the task type plus a rate per kilometre of
  estimated road distance. Queue-sitting adds a rate for the waiting time.
  Prices are rounded up to the next K5. The app mirrors this formula in
  `lib/models/pricing.dart`.
  """

  import Ecto.Query, warn: false
  import Ecto.Changeset, only: [add_error: 4, get_field: 2, put_change: 3]

  alias Runners.Accounts.User
  alias Runners.Pricing.PriceOffer
  alias Runners.Repo
  alias Runners.Tasks.Task

  # {base kwacha, kwacha per km}
  @rates %{
    delivery: {20, 5},
    store_pickup: {30, 5},
    home_chore: {50, 0},
    queue_sitting: {20, 0},
    top_up: {15, 0}
  }
  @queue_per_hour 20
  @default_wait 120
  @road_factor 1.3
  @earth_radius_meters 6_371_000
  @offer_minutes 15
  @max_offers 10
  @min_tip_cap 500

  @doc """
  The fixed price and offer range for an errand. Business accounts get about
  20% off deliveries.
  """
  def price_for(task, opts \\ [])

  def price_for(%Task{task_type: type} = task, opts) when is_map_key(@rates, type) do
    {base, per_km} = @rates[type]
    tenths_km = distance_tenths(task)

    wait =
      if type == :queue_sitting,
        do: round((task.max_wait_minutes || @default_wait) * @queue_per_hour * 10 / 60),
        else: 0

    tenths = base * 10 + per_km * tenths_km + wait
    standard = div(tenths + 49, 50) * 5

    price =
      if type == :delivery and Keyword.get(opts, :business, false),
        do: max(15, div(standard * 4, 25) * 5),
        else: standard

    minimum = max(10, div(price + 9, 10) * 5)

    %{
      price: money(price),
      discount: money(standard - price),
      base: money(base),
      distance_km: if(per_km > 0, do: tenths_km / 10),
      min_offer: money(minimum),
      max_offer: money(price * 3)
    }
  end

  def price_for(_task, _opts), do: nil

  defp distance_tenths(%Task{task_type: type} = task) when type in [:delivery, :store_pickup] do
    with a when is_number(a) <- task.pickup_lat,
         b when is_number(b) <- task.pickup_lng,
         c when is_number(c) <- task.dropoff_lat,
         d when is_number(d) <- task.dropoff_lng do
      meters = haversine(a, b, c, d) * @road_factor
      meters = if type == :delivery and task.return_signed, do: meters * 2, else: meters
      round(meters / 100)
    else
      _ -> 0
    end
  end

  defp distance_tenths(_task), do: 0

  defp haversine(lat1, lng1, lat2, lng2) do
    rad = :math.pi() / 180
    dlat = (lat2 - lat1) * rad
    dlng = (lng2 - lng1) * rad

    h =
      :math.pow(:math.sin(dlat / 2), 2) +
        :math.cos(lat1 * rad) * :math.cos(lat2 * rad) * :math.pow(:math.sin(dlng / 2), 2)

    @earth_radius_meters * 2 * :math.asin(:math.sqrt(min(h, 1.0)))
  end

  defp money(value), do: value |> Decimal.new() |> Decimal.round(2)

  @doc """
  Sets the price on a task changeset.

  `fixed` errands take the quoted price. `offer` errands keep the requester's
  price within the allowed range. Requests from older apps that send only
  `estimated_cost` are kept as offers.
  """
  def apply_price(changeset, attrs, opts \\ []) do
    repeat? = Keyword.get(opts, :repeat, false)
    mode = attrs["pricing_mode"]
    given = attrs["estimated_cost"]
    task = Ecto.Changeset.apply_changes(changeset)

    case {mode, price_for(task, opts)} do
      {_, nil} ->
        changeset

      {mode, _} when mode not in [nil, "", "fixed", "offer"] ->
        add_error(changeset, :pricing_mode, "must be fixed or offer", [])

      {mode, quoted} ->
        changeset =
          changeset
          |> put_change(:fixed_price, quoted.price)
          |> put_change(:distance_km, quoted.distance_km)

        changeset =
          case mode do
            "fixed" ->
              fixed(changeset, quoted, given, repeat?)

            "offer" ->
              offer(changeset, quoted, repeat?)

            _ ->
              legacy(changeset, quoted)
          end

        discount =
          if get_field(changeset, :pricing_mode) == :fixed and Decimal.gt?(quoted.discount, 0),
            do: quoted.discount

        put_change(changeset, :business_discount, discount)
    end
  end

  defp fixed(changeset, quoted, given, repeat?) do
    changeset =
      changeset
      |> put_change(:pricing_mode, :fixed)
      |> put_change(:estimated_cost, quoted.price)

    with false <- repeat?,
         true <- given not in [nil, ""],
         {:ok, seen} <- parse(given),
         false <- Decimal.equal?(seen, quoted.price) do
      add_error(changeset, :estimated_cost, "price changed", validation: :price_changed)
    else
      _ -> changeset
    end
  end

  defp offer(changeset, quoted, repeat?) do
    changeset = put_change(changeset, :pricing_mode, :offer)

    case get_field(changeset, :estimated_cost) do
      %Decimal{} = amount when not repeat? ->
        amount = Decimal.round(amount, 2)

        if Decimal.compare(amount, quoted.min_offer) == :lt or
             Decimal.compare(amount, quoted.max_offer) == :gt do
          add_error(
            changeset,
            :estimated_cost,
            "must be between K#{whole(quoted.min_offer)} and K#{whole(quoted.max_offer)}",
            []
          )
        else
          put_change(changeset, :estimated_cost, amount)
        end

      _ ->
        changeset
    end
  end

  defp legacy(changeset, quoted) do
    case {get_field(changeset, :pricing_mode), get_field(changeset, :estimated_cost)} do
      {:fixed, _} ->
        put_change(changeset, :estimated_cost, quoted.price)

      {:offer, _} ->
        changeset

      {nil, nil} ->
        fixed(changeset, quoted, nil, true)

      {nil, _} when changeset.data.__meta__.state == :built ->
        put_change(changeset, :pricing_mode, :offer)

      {nil, _} ->
        changeset
    end
  end

  def whole(%Decimal{} = value) do
    value |> Decimal.normalize() |> Decimal.to_string(:normal)
  end

  def price_changed?(%Ecto.Changeset{errors: errors}) do
    Enum.any?(errors, fn {_, {_, opts}} -> opts[:validation] == :price_changed end)
  end

  def parse(value) when is_binary(value) or is_number(value) do
    with {:ok, amount} <- Decimal.cast(value),
         false <- Decimal.nan?(amount) or Decimal.inf?(amount),
         true <- Decimal.gt?(amount, 0) and Decimal.compare(amount, 10_000_000) != :gt,
         amount = Decimal.round(amount, 2),
         true <- Decimal.gt?(amount, 0) do
      {:ok, amount}
    else
      _ -> {:error, :invalid_price}
    end
  end

  def parse(_value), do: {:error, :invalid_price}

  @doc "The highest counter offer a runner can make."
  def max_counter(%Task{} = task) do
    fixed = task.fixed_price || task.estimated_cost
    Decimal.max(Decimal.mult(fixed, 3), Decimal.add(task.estimated_cost, 5))
  end

  @doc "The highest tip for a finished errand."
  def max_tip(%Task{estimated_cost: cost}), do: Decimal.max(cost, @min_tip_cap)

  @doc "Loads the live counter offers on posted offer errands."
  def load_offers(tasks) when is_list(tasks) do
    ids = for %Task{status: :posted, pricing_mode: :offer, id: id} <- tasks, do: id

    offers =
      if ids == [] do
        %{}
      else
        from(o in PriceOffer,
          where: o.task_id in ^ids and o.status == :pending and o.expires_at > ^now(),
          order_by: [asc: o.amount, asc: o.inserted_at],
          preload: :runner
        )
        |> Repo.all()
        |> Enum.group_by(& &1.task_id)
      end

    Enum.map(tasks, &%{&1 | price_offers: Map.get(offers, &1.id, [])})
  end

  def load_offers(%Task{} = task), do: task |> List.wrap() |> load_offers() |> hd()

  @doc "Records or replaces a runner's counter offer."
  def counter(%Task{} = task, %User{role: :runner, is_verified: true} = runner, value) do
    with {:ok, amount} <- parse(value) do
      locked(task.id, fn task ->
        cond do
          task.requester_id == runner.id ->
            Repo.rollback(:forbidden)

          not negotiable?(task) ->
            Repo.rollback(:not_negotiable)

          Decimal.compare(amount, task.estimated_cost) != :gt or
              Decimal.compare(amount, max_counter(task)) == :gt ->
            Repo.rollback(:invalid_counter)

          true ->
            upsert_offer(task, runner, amount)
        end
      end)
    end
  end

  def counter(_task, %User{role: :runner}, _value), do: {:error, :verification_required}
  def counter(_task, _user, _value), do: {:error, :forbidden}

  defp upsert_offer(task, runner, amount) do
    now = now()

    others =
      Repo.aggregate(
        from(o in PriceOffer,
          where:
            o.task_id == ^task.id and o.runner_id != ^runner.id and o.status == :pending and
              o.expires_at > ^now
        ),
        :count
      )

    if others >= @max_offers, do: Repo.rollback(:too_many_offers)

    offer =
      Repo.get_by(PriceOffer, task_id: task.id, runner_id: runner.id) ||
        %PriceOffer{task_id: task.id, runner_id: runner.id}

    offer
    |> Ecto.Changeset.change(
      amount: amount,
      status: :pending,
      expires_at: DateTime.add(now, @offer_minutes * 60)
    )
    |> Repo.insert_or_update!()
    |> Map.put(:runner, runner)
  end

  defp negotiable?(%Task{status: :posted, pricing_mode: :offer, runner_id: nil} = task),
    do: Runners.Schedules.open?(task)

  defp negotiable?(_task), do: false

  @doc "The requester turns down a counter offer, or its runner withdraws it."
  def drop_offer(%Task{} = task, %User{} = user, offer_id) do
    with {:ok, uuid} <- cast_id(offer_id) do
      locked(task.id, fn task ->
        offer = Repo.get_by(PriceOffer, id: uuid, task_id: task.id) || Repo.rollback(:not_found)

        status =
          cond do
            task.requester_id == user.id -> :declined
            offer.runner_id == user.id -> :withdrawn
            true -> Repo.rollback(:forbidden)
          end

        if offer.status != :pending, do: Repo.rollback(:offer_gone)
        offer |> Ecto.Changeset.change(status: status) |> Repo.update!()
      end)
    end
  end

  @doc """
  The requester accepts a counter offer. The runner is assigned at that price.
  `seen` is the amount the requester was shown.
  """
  def accept_offer(%Task{requester_id: id} = task, %User{id: id}, offer_id, seen, pin) do
    with {:ok, uuid} <- cast_id(offer_id),
         {:ok, seen} <- optional(seen) do
      locked(task.id, fn task ->
        if task.status != :posted or task.runner_id, do: Repo.rollback(:conflict)
        unless negotiable?(task), do: Repo.rollback(:not_negotiable)

        offer =
          from(o in PriceOffer, where: o.id == ^uuid and o.task_id == ^task.id, preload: :runner)
          |> Repo.one() || Repo.rollback(:not_found)

        cond do
          offer.status != :pending or DateTime.compare(offer.expires_at, now()) != :gt ->
            Repo.rollback(:offer_gone)

          seen && not Decimal.equal?(seen, offer.amount) ->
            Repo.rollback(:price_changed)

          offer.runner.role != :runner or offer.runner.is_verified != true or
              offer.runner.blocked ->
            Repo.rollback(:offer_gone)

          true ->
            offer |> Ecto.Changeset.change(status: :accepted) |> Repo.update!()
            close_offers(task.id)

            task
            |> Ecto.Changeset.change(
              status: :assigned,
              runner_id: offer.runner_id,
              estimated_cost: offer.amount,
              handover_pin: pin,
              handover_attempts: 0
            )
            |> Repo.update!()
        end
      end)
    end
  end

  def accept_offer(_task, _user, _offer_id, _seen, _pin), do: {:error, :forbidden}

  def optional(nil), do: {:ok, nil}
  def optional(""), do: {:ok, nil}
  def optional(value), do: parse(value)

  def close_offers(task_id) do
    Repo.update_all(
      from(o in PriceOffer, where: o.task_id == ^task_id and o.status == :pending),
      set: [status: :closed, updated_at: now()]
    )

    :ok
  end

  @doc "The requester adds one tip after the errand is completed."
  def tip(%Task{requester_id: id} = task, %User{id: id}, value) do
    with {:ok, amount} <- parse(value) do
      cond do
        task.status != :completed or is_nil(task.runner_id) ->
          {:error, :invalid_transition}

        task.tip_amount ->
          {:error, :already_tipped}

        Decimal.compare(amount, max_tip(task)) == :gt ->
          {:error, :invalid_tip}

        true ->
          now = now()

          from(t in Task,
            where: t.id == ^task.id and t.status == :completed and is_nil(t.tip_amount)
          )
          |> Repo.update_all(set: [tip_amount: amount, tipped_at: now, updated_at: now])
          |> case do
            {1, _} -> :ok
            {0, _} -> {:error, :already_tipped}
          end
      end
    end
  end

  def tip(_task, _user, _value), do: {:error, :forbidden}

  defp cast_id(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> {:ok, uuid}
      :error -> {:error, :not_found}
    end
  end

  defp locked(id, fun) do
    Repo.transaction(fn ->
      task =
        Repo.one(from t in Task, where: t.id == ^id, lock: "FOR UPDATE") ||
          Repo.rollback(:task_not_found)

      fun.(task)
    end)
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
