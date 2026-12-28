defmodule Runners.Growth do
  @moduledoc """
  Runner earnings, busy areas, student and community runners, referrals, and
  business accounts.

  Days and weeks follow Lusaka time (UTC+2). Weeks start on Monday.
  """

  import Ecto.Query, warn: false

  alias Runners.Accounts.User
  alias Runners.Audit
  alias Runners.Geospatial.Point
  alias Runners.Repo
  alias Runners.Schedules
  alias Runners.Tasks.Task

  @offset 2 * 3600
  @reward 10
  @code_alphabet ~c"ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
  @cell 0.01
  @busy_days 7
  @busy_radius_km 20

  def reward, do: @reward

  # Earnings

  def earnings(user, now \\ now())

  def earnings(%User{role: :runner, id: id}, now) do
    today = local_date(now)
    week_start = Date.beginning_of_week(today, :monday)
    first = Enum.min([week_start, Date.add(today, -6)], Date)

    tasks =
      from(t in Task,
        where:
          t.runner_id == ^id and t.status == :completed and
            coalesce(t.completed_at, t.updated_at) >= ^start_of(first),
        order_by: [desc: coalesce(t.completed_at, t.updated_at)]
      )
      |> Repo.all()
      |> Enum.map(&{local_date(finished_at(&1)), &1})

    week = for {date, task} <- tasks, Date.compare(date, week_start) != :lt, do: task
    day = for {^today, task} <- tasks, do: task

    days =
      for back <- 6..0//-1 do
        date = Date.add(today, -back)
        on_day = for {^date, task} <- tasks, do: task
        %{date: date, total: total(on_day), errands: length(on_day)}
      end

    {:ok,
     %{
       today: summary(day),
       week: summary(week),
       days: days,
       recent:
         for task <- Enum.take(week, 30) do
           %{
             id: task.id,
             title: task.title,
             task_type: task.task_type,
             fee: task.estimated_cost,
             tip: task.tip_amount,
             completed_at: finished_at(task)
           }
         end
     }}
  end

  def earnings(%User{}, _now), do: {:error, :forbidden}

  defp finished_at(task), do: task.completed_at || task.updated_at

  defp summary(tasks) do
    %{
      total: total(tasks),
      fees: sum(tasks, & &1.estimated_cost),
      tips: sum(tasks, & &1.tip_amount),
      errands: length(tasks)
    }
  end

  defp total(tasks), do: Decimal.add(sum(tasks, & &1.estimated_cost), sum(tasks, & &1.tip_amount))

  defp sum(tasks, fun) do
    Enum.reduce(tasks, Decimal.new("0.00"), fn task, acc ->
      case fun.(task) do
        nil -> acc
        value -> Decimal.add(acc, value)
      end
    end)
  end

  # Busy areas

  @doc """
  Areas where errands have started over the last week. Errands are grouped
  into cells of about 1 km so no single address is shown.
  """
  def busy_areas(user, near \\ nil, now \\ now())

  def busy_areas(%User{role: role}, near, now) when role in [:runner, :admin] do
    since = DateTime.add(now, -@busy_days * 86_400)
    horizon = Schedules.horizon(now)

    query =
      from t in Task,
        where:
          t.status != :cancelled and
            coalesce(t.scheduled_for, t.inserted_at) >= ^since and
            coalesce(t.scheduled_for, t.inserted_at) <= ^horizon,
        select: %{
          lat: coalesce(t.pickup_lat, t.dropoff_lat),
          lng: coalesce(t.pickup_lng, t.dropoff_lng),
          at: coalesce(t.scheduled_for, t.inserted_at),
          status: t.status
        }

    points =
      query
      |> near_query(near)
      |> Repo.all()
      |> Enum.filter(&(is_number(&1.lat) and is_number(&1.lng)))

    hour = now.hour

    areas =
      points
      |> Enum.group_by(&{floor(&1.lat / @cell), floor(&1.lng / @cell)})
      |> Enum.map(fn {{row, col}, group} ->
        open = Enum.count(group, &(&1.status == :posted))
        usual = Enum.count(group, &same_time?(&1.at.hour, hour))

        %{
          lat: Float.round((row + 0.5) * @cell, 4),
          lng: Float.round((col + 0.5) * @cell, 4),
          errands: length(group),
          open: open,
          score: length(group) + usual + open * 3
        }
      end)
      |> Enum.sort_by(&{-&1.score, &1.lat, &1.lng})
      |> Enum.take(30)

    top = areas |> Enum.map(& &1.score) |> Enum.max(fn -> 1 end)

    areas =
      Enum.map(areas, fn area ->
        area
        |> Map.put(:heat, Float.round(area.score / top, 2))
        |> Map.delete(:score)
      end)

    {:ok, %{days: @busy_days, areas: areas}}
  end

  def busy_areas(%User{}, _near, _now), do: {:error, :forbidden}

  defp near_query(query, nil), do: query

  defp near_query(query, %{lat: lat, lng: lng}) do
    dlat = @busy_radius_km / 111.0
    dlng = @busy_radius_km / (111.0 * max(:math.cos(lat * :math.pi() / 180), 0.1))

    from t in query,
      where:
        coalesce(t.pickup_lat, t.dropoff_lat) >= ^(lat - dlat) and
          coalesce(t.pickup_lat, t.dropoff_lat) <= ^(lat + dlat) and
          coalesce(t.pickup_lng, t.dropoff_lng) >= ^(lng - dlng) and
          coalesce(t.pickup_lng, t.dropoff_lng) <= ^(lng + dlng)
  end

  defp same_time?(a, b) do
    diff = abs(a - b)
    min(diff, 24 - diff) <= 2
  end

  # Student and community runners

  def set_community(%User{role: :runner} = user, attrs) do
    user
    |> User.community_changeset(attrs)
    |> Repo.update()
    |> reload()
  end

  def set_community(%User{}, _attrs), do: {:error, :forbidden}

  # Business accounts

  def set_business(%User{role: :admin}, _attrs), do: {:error, :forbidden}

  def set_business(%User{} = user, attrs) do
    with {:ok, attrs} <- business_location(attrs) do
      user
      |> User.business_changeset(attrs)
      |> Repo.update()
      |> reload()
    end
  end

  def clear_business(%User{} = user) do
    user |> User.clear_business_changeset() |> Repo.update() |> reload()
  end

  defp business_location(%{"business_location" => value} = attrs) do
    with {:ok, point} <- Point.parse(value) do
      attrs =
        attrs
        |> Map.delete("business_location")
        |> Map.put("business_lat", point && point.lat)
        |> Map.put("business_lng", point && point.lng)

      attrs =
        if point,
          do: attrs,
          else: Map.merge(attrs, %{"business_address" => nil, "business_landmark" => nil})

      {:ok, attrs}
    end
  end

  defp business_location(attrs),
    do: {:ok, Map.drop(attrs, ["business_lat", "business_lng"])}

  @doc "This week's errands for a business account."
  def business_summary(%User{} = user, now \\ now()) do
    if User.business?(user) do
      since = now |> local_date() |> Date.beginning_of_week(:monday) |> start_of()

      tasks =
        from(t in Task,
          where: t.requester_id == ^user.id and t.status != :cancelled and t.inserted_at >= ^since
        )
        |> Repo.all()

      {:ok,
       %{
         errands: length(tasks),
         completed: Enum.count(tasks, &(&1.status == :completed)),
         spend: sum(tasks, & &1.estimated_cost),
         saved: sum(tasks, & &1.business_discount)
       }}
    else
      {:error, :not_found}
    end
  end

  # Referrals

  @doc "Applies signup extras: a referral code, runner group, or business."
  def on_signup(%User{} = user, attrs) do
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

    with {:ok, user} <- signup_referral(user, attrs["referral_code"]),
         {:ok, user} <- signup_community(user, attrs),
         {:ok, user} <- signup_business(user, attrs) do
      {:ok, ensure_code(user)}
    end
  end

  defp signup_referral(user, code) when code in [nil, ""], do: {:ok, user}

  defp signup_referral(user, code) do
    with {:ok, referrer} <- find_referrer(user, code) do
      user |> Ecto.Changeset.change(referred_by_id: referrer.id) |> Repo.update()
    end
  end

  defp signup_community(%User{role: :runner} = user, %{"runner_kind" => kind} = attrs)
       when kind in ["student", "community"] do
    user |> User.community_changeset(attrs) |> Repo.update()
  end

  defp signup_community(user, _attrs), do: {:ok, user}

  defp signup_business(%User{role: :requester} = user, %{"business_name" => name} = attrs)
       when is_binary(name) and name != "" do
    attrs = Map.take(attrs, ["business_name", "business_kind"])
    user |> User.business_changeset(attrs) |> Repo.update()
  end

  defp signup_business(user, _attrs), do: {:ok, user}

  defp find_referrer(user, code) when is_binary(code) do
    code = code |> String.trim() |> String.upcase() |> String.replace(~r/[\s-]/, "")

    case code != "" && Repo.get_by(User, referral_code: code) do
      %User{blocked: false, role: role} = referrer
      when role in [:requester, :runner] and referrer.id != user.id ->
        {:ok, referrer}

      _ ->
        {:error, :invalid_referral}
    end
  end

  defp find_referrer(_user, _code), do: {:error, :invalid_referral}

  def ensure_code(%User{referral_code: code} = user) when is_binary(code), do: user

  def ensure_code(%User{} = user) do
    code = new_code()

    if Repo.exists?(from u in User, where: u.referral_code == ^code) do
      ensure_code(user)
    else
      Repo.update_all(from(u in User, where: u.id == ^user.id and is_nil(u.referral_code)),
        set: [referral_code: code]
      )

      %{user | referral_code: Repo.get!(User, user.id).referral_code}
    end
  end

  defp new_code do
    for <<byte <- :crypto.strong_rand_bytes(6)>>, into: "" do
      <<Enum.at(@code_alphabet, rem(byte, length(@code_alphabet)))>>
    end
  end

  def referrals(%User{role: :admin}), do: {:error, :forbidden}

  def referrals(%User{} = user) do
    user = ensure_code(user)

    invited =
      from(u in User,
        where: u.referred_by_id == ^user.id,
        order_by: [desc: u.inserted_at],
        select: %{
          full_name: u.full_name,
          role: u.role,
          rewarded: not is_nil(u.referral_rewarded_at)
        }
      )
      |> Repo.all()

    successful = Enum.count(invited, & &1.rewarded)
    own = if user.referral_rewarded_at, do: 1, else: 0
    referrer = user.referred_by_id && Repo.get(User, user.referred_by_id)

    {:ok,
     %{
       code: user.referral_code,
       reward: @reward,
       invited: length(invited),
       successful: successful,
       earned: (successful + own) * @reward,
       referred_by: referrer && first_name(referrer.full_name),
       can_redeem: can_redeem?(user),
       people:
         invited
         |> Enum.take(50)
         |> Enum.map(&%{&1 | full_name: first_name(&1.full_name)})
     }}
  end

  defp first_name(name), do: name |> String.split() |> List.first()

  defp can_redeem?(%User{referred_by_id: nil, id: id}) do
    not Repo.exists?(
      from t in Task,
        where: t.status == :completed and (t.requester_id == ^id or t.runner_id == ^id)
    )
  end

  defp can_redeem?(_user), do: false

  @doc "Lets a new user add a referral code before their first finished errand."
  def redeem(%User{role: :admin}, _code), do: {:error, :forbidden}

  def redeem(%User{} = user, code) do
    user = Repo.get!(User, user.id)

    with true <- can_redeem?(user) || {:error, :referral_closed},
         {:ok, referrer} <- find_referrer(user, code),
         true <- referrer.referred_by_id != user.id || {:error, :invalid_referral} do
      {count, _} =
        Repo.update_all(from(u in User, where: u.id == ^user.id and is_nil(u.referred_by_id)),
          set: [referred_by_id: referrer.id]
        )

      if count == 1,
        do: referrals(Repo.get!(User, user.id)),
        else: {:error, :referral_closed}
    end
  end

  @doc "Rewards both sides of a referral after the invited user's first errand."
  def reward_referrals(%Task{status: :completed} = task) do
    for id <- Enum.uniq([task.requester_id, task.runner_id]), is_binary(id) do
      user = Repo.get(User, id)

      # An errand between the two people in a referral doesn't count.
      if user && user.referred_by_id && is_nil(user.referral_rewarded_at) &&
           user.referred_by_id not in [task.requester_id, task.runner_id] do
        {count, _} =
          Repo.update_all(
            from(u in User, where: u.id == ^id and is_nil(u.referral_rewarded_at)),
            set: [referral_rewarded_at: now()]
          )

        if count == 1 do
          Audit.record!(
            user,
            "user.referral_rewarded",
            %{"name" => user.full_name, "amount" => Integer.to_string(@reward)},
            subject_type: "user",
            subject_id: user.referred_by_id
          )
        end
      end
    end

    :ok
  end

  def reward_referrals(_task), do: :ok

  defp reload({:ok, user}), do: {:ok, Repo.preload(user, :runner_profile, force: true)}
  defp reload(error), do: error

  defp local_date(at), do: at |> DateTime.add(@offset) |> DateTime.to_date()

  defp start_of(date) do
    date |> DateTime.new!(~T[00:00:00], "Etc/UTC") |> DateTime.add(-@offset)
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
