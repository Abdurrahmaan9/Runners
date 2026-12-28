defmodule Runners.Geospatial do
  @moduledoc """
  Nearby-runner search and high-frequency location ingestion.

  GPS pings are written to Redis on every call. Runner coordinates are
  updated on the first ping and again after the configured sync interval so
  nearby search does not write on every 10 second update.
  """

  import Ecto.Query, warn: false

  alias Runners.Accounts.RunnerProfile
  alias Runners.Accounts.User
  alias Runners.Geospatial.Point
  alias Runners.Repo

  require Logger

  @redis_ttl_seconds 120
  @earth_radius_meters 6_371_000

  @doc """
  Lists online runners within `radius_in_meters` of a WGS84 coordinate.

  Distance uses the haversine formula on stored latitude and longitude.
  """
  def list_nearby_runners(lat, lng, radius_in_meters)
      when is_number(lat) and is_number(lng) and is_number(radius_in_meters) do
    unless Point.valid?(lat, lng) do
      raise ArgumentError, "coordinates are out of bounds"
    end

    unless radius_in_meters > 0 do
      raise ArgumentError, "radius_in_meters must be greater than zero"
    end

    lat = lat * 1.0
    lng = lng * 1.0
    radius_in_meters = radius_in_meters * 1.0

    RunnerProfile
    |> join(:inner, [profile], user in assoc(profile, :user))
    |> where([profile, _user], profile.is_online == true)
    |> where(
      [profile, _user],
      not is_nil(profile.current_lat) and not is_nil(profile.current_lng)
    )
    |> where([_profile, user], user.role == :runner)
    |> where(
      [profile, _user],
      fragment(
        """
        (? * 2 * asin(sqrt(least(1.0,
          power(sin(radians(? - ?) / 2), 2) +
          cos(radians(?)) * cos(radians(?)) *
          power(sin(radians(? - ?) / 2), 2)
        )))) <= ?
        """,
        ^@earth_radius_meters,
        profile.current_lat,
        ^lat,
        ^lat,
        profile.current_lat,
        profile.current_lng,
        ^lng,
        ^radius_in_meters
      )
    )
    |> preload([_profile, user], user: user)
    |> Repo.all()
  end

  @doc """
  Stores a runner GPS ping.

  Returns `{:ok, %{profile: profile, persisted: persisted, lat: lat, lng: lng}}`
  when the ping is accepted. `persisted` is true when this ping was also written
  to PostgreSQL.
  """
  def record_location(user, lat, lng, opts \\ [])

  def record_location(%User{role: :runner} = user, lat, lng, opts) do
    require_online = Keyword.get(opts, :require_online, true)

    with {:ok, point} <- Point.parse(%{lat: lat, lng: lng}),
         %RunnerProfile{} = profile <- profile_for(user),
         :ok <- maybe_online(profile, require_online),
         :ok <- cache_ping(user.id, point) do
      if sync_due?(profile) do
        case persist_location(profile, point) do
          {:ok, profile} ->
            {:ok,
             %{
               profile: profile,
               persisted: true,
               lat: point.lat,
               lng: point.lng
             }}

          {:error, reason} ->
            {:error, reason}
        end
      else
        {:ok,
         %{
           profile: profile,
           persisted: false,
           lat: point.lat,
           lng: point.lng
         }}
      end
    else
      nil -> {:error, :runner_profile_not_found}
      {:error, :runner_offline} -> {:error, :runner_offline}
      {:error, :invalid_coordinates} -> {:error, :invalid_coordinates}
    end
  end

  def record_location(%User{}, _lat, _lng, _opts), do: {:error, :forbidden}

  @max_batch 500

  @doc """
  Stores GPS pings a runner queued while offline.

  Pings tied to one of the runner's errands are kept as that errand's trail.
  The newest ping becomes the runner's current position when it is fresher
  than the stored one. Invalid pings are skipped so one bad point can't block
  the queue.
  """
  def record_batch(%User{role: :runner} = user, pings)
      when is_list(pings) and length(pings) <= @max_batch do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    parsed =
      pings
      |> Enum.flat_map(&parse_ping(&1, now))
      |> Enum.sort_by(& &1.recorded_at, DateTime)

    task_ids = parsed |> Enum.map(& &1.task_id) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    tasks =
      from(t in Runners.Tasks.Task, where: t.id in ^task_ids and t.runner_id == ^user.id)
      |> Repo.all()
      |> Map.new(&{&1.id, &1})

    rows =
      for %{task_id: task_id} = ping <- parsed, Map.has_key?(tasks, task_id) do
        %{
          id: Ecto.UUID.generate(),
          task_id: task_id,
          runner_id: user.id,
          lat: ping.lat,
          lng: ping.lng,
          recorded_at: ping.recorded_at
        }
      end

    {stored, _} =
      Repo.insert_all(Runners.Geospatial.LocationPing, rows,
        on_conflict: :nothing,
        conflict_target: [:task_id, :recorded_at]
      )

    latest = List.last(parsed)
    applied = if latest, do: apply_latest(user, latest), else: false

    live =
      for {task_id, task} <- tasks,
          Runners.Tasks.active?(task),
          ping = parsed |> Enum.filter(&(&1.task_id == task_id)) |> List.last(),
          applied and ping == latest do
        {task_id, ping}
      end

    {:ok, %{accepted: length(parsed), stored: stored, live: live}}
  end

  def record_batch(%User{role: :runner}, _pings), do: {:error, :invalid_coordinates}
  def record_batch(%User{}, _pings), do: {:error, :forbidden}

  defp parse_ping(%{} = ping, now) do
    with {:ok, %{lat: lat, lng: lng}} <- Point.parse(ping),
         at when is_binary(at) <- ping["recorded_at"],
         {:ok, recorded_at, _} <- DateTime.from_iso8601(at),
         recorded_at = DateTime.truncate(recorded_at, :second),
         true <- DateTime.diff(now, recorded_at) <= 86_400 do
      recorded_at = if DateTime.compare(recorded_at, now) == :gt, do: now, else: recorded_at

      task_id =
        case Ecto.UUID.cast(ping["task_id"]) do
          {:ok, id} -> id
          :error -> nil
        end

      [%{lat: lat, lng: lng, recorded_at: recorded_at, task_id: task_id}]
    else
      _ -> []
    end
  end

  defp parse_ping(_ping, _now), do: []

  defp apply_latest(user, ping) do
    case profile_for(user) do
      %RunnerProfile{last_location_update: last} = profile
      when is_nil(last) ->
        save_latest(user, profile, ping)

      %RunnerProfile{last_location_update: last} = profile ->
        if DateTime.compare(ping.recorded_at, last) == :gt,
          do: save_latest(user, profile, ping),
          else: false

      nil ->
        false
    end
  end

  defp save_latest(user, profile, ping) do
    cache_ping(user.id, ping)

    profile
    |> RunnerProfile.changeset(%{
      current_lat: ping.lat,
      current_lng: ping.lng,
      last_location_update: ping.recorded_at
    })
    |> Repo.update!()

    true
  end

  @doc "The freshest known position of a runner, or nil."
  def latest_location(user_id) do
    cached_location(user_id) || stored_location(user_id)
  end

  defp cached_location(user_id) do
    with pid when is_pid(pid) <- Process.whereis(Runners.Redis),
         {:ok, payload} when is_binary(payload) <-
           Redix.command(Runners.Redis, ["GET", redis_key(user_id)]),
         {:ok, %{"lat" => lat, "lng" => lng, "recorded_at" => at}} <- Jason.decode(payload) do
      %{lat: lat, lng: lng, recorded_at: at}
    else
      _ -> nil
    end
  catch
    :exit, _reason -> nil
  end

  defp stored_location(user_id) do
    case Repo.get_by(RunnerProfile, user_id: user_id) do
      %RunnerProfile{current_lat: lat, current_lng: lng} = profile
      when is_number(lat) and is_number(lng) ->
        %{lat: lat, lng: lng, recorded_at: profile.last_location_update}

      _ ->
        nil
    end
  end

  def sync_interval_seconds do
    Application.get_env(:runners, :location_sync_interval_seconds, 30)
  end

  defp profile_for(%User{id: id}), do: Repo.get_by(RunnerProfile, user_id: id)

  defp maybe_online(_profile, false), do: :ok
  defp maybe_online(profile, true), do: ensure_online(profile)

  defp ensure_online(%RunnerProfile{is_online: true}), do: :ok
  defp ensure_online(%RunnerProfile{}), do: {:error, :runner_offline}

  defp sync_due?(%RunnerProfile{last_location_update: nil}), do: true

  defp sync_due?(%RunnerProfile{last_location_update: last}) do
    DateTime.diff(DateTime.utc_now(), last, :second) >= sync_interval_seconds()
  end

  defp persist_location(profile, point) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    profile
    |> RunnerProfile.changeset(%{
      current_lat: point.lat,
      current_lng: point.lng,
      last_location_update: now
    })
    |> Repo.update()
  end

  defp cache_ping(user_id, %{lat: lat, lng: lng}) do
    if is_nil(Process.whereis(Runners.Redis)) do
      :ok
    else
      cache_ping(user_id, lng, lat)
    end
  end

  defp cache_ping(user_id, lng, lat) do
    payload =
      Jason.encode!(%{
        user_id: user_id,
        lat: lat,
        lng: lng,
        recorded_at: DateTime.utc_now() |> DateTime.to_iso8601()
      })

    try do
      case Redix.command(Runners.Redis, [
             "SET",
             redis_key(user_id),
             payload,
             "EX",
             Integer.to_string(@redis_ttl_seconds)
           ]) do
        {:ok, "OK"} ->
          :ok

        {:error, reason} ->
          Logger.warning("runner location cache failed: #{inspect(reason)}")
          :ok
      end
    catch
      :exit, reason ->
        Logger.warning("runner location cache unavailable: #{inspect(reason)}")
        :ok
    end
  end

  defp redis_key(user_id), do: "runner:location:#{user_id}"
end
