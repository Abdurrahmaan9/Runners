defmodule Runners.Safety do
  @moduledoc """
  Runner verification, trip sharing, and SOS alerts.
  """

  import Ecto.Query, warn: false

  alias Runners.Accounts.RunnerProfile
  alias Runners.Accounts.User
  alias Runners.Audit
  alias Runners.Geospatial
  alias Runners.Geospatial.Point
  alias Runners.Repo
  alias Runners.Safety.SosAlert
  alias Runners.Safety.Vault
  alias Runners.Safety.Verification
  alias Runners.Tasks
  alias Runners.Tasks.Media
  alias Runners.Tasks.Task

  @documents %{"nrc_front" => :nrc_front, "nrc_back" => :nrc_back, "selfie" => :selfie}
  @vehicles ~w(bike motorbike car)
  @share_hours 12

  @summary_fields [
    :id,
    :user_id,
    :status,
    :vehicle,
    :rejection_reason,
    :reviewed_at,
    :inserted_at,
    :updated_at
  ]

  # Verification

  def my_verification(%User{role: :runner} = user) do
    {:ok, summary_for(user.id)}
  end

  def my_verification(%User{}), do: {:error, :forbidden}

  def submit_verification(%User{role: :runner, is_verified: true}, _params),
    do: {:error, :already_verified}

  def submit_verification(%User{role: :runner} = user, params) do
    with {:ok, nrc} <- normalize_nrc(params["nrc_number"]),
         {:ok, vehicle} <- normalize_vehicle(params["vehicle"]),
         {:ok, front} <- Media.decode_photo(params["nrc_front"]),
         {:ok, back} <- Media.decode_photo(params["nrc_back"]),
         {:ok, selfie} <- Media.decode_photo(params["selfie"]) do
      attrs = %{
        user_id: user.id,
        status: :pending,
        nrc_number: Vault.encrypt(nrc),
        nrc_front: Vault.encrypt(front),
        nrc_back: Vault.encrypt(back),
        selfie: Vault.encrypt(selfie),
        vehicle: vehicle,
        rejection_reason: nil,
        reviewed_by_id: nil,
        reviewed_at: nil
      }

      {:ok, verification} =
        %Verification{}
        |> Ecto.Changeset.change(attrs)
        |> Repo.insert(
          on_conflict: {:replace_all_except, [:id, :user_id, :inserted_at]},
          conflict_target: :user_id,
          returning: @summary_fields
        )

      Audit.record!(user, "runner.verification_submitted", %{"name" => user.full_name},
        subject_type: "user",
        subject_id: user.id
      )

      {:ok, verification}
    end
  end

  def submit_verification(%User{}, _params), do: {:error, :forbidden}

  def list_verifications(%User{role: :admin}) do
    verifications =
      from(v in Verification,
        select: struct(v, ^@summary_fields),
        order_by: [
          asc: fragment("CASE WHEN ? = 'pending' THEN 0 ELSE 1 END", v.status),
          desc: v.updated_at
        ],
        limit: 100,
        preload: :user
      )
      |> Repo.all()

    {:ok, verifications}
  end

  def list_verifications(%User{}), do: {:error, :forbidden}

  def get_verification(%User{role: :admin}, id) do
    with {:ok, uuid} <- cast_id(id),
         %Verification{} = verification <-
           Repo.one(
             from v in Verification,
               where: v.id == ^uuid,
               select: struct(v, ^[:nrc_number | @summary_fields]),
               preload: :user
           ),
         {:ok, nrc} <- Vault.decrypt(verification.nrc_number) do
      {:ok, verification, nrc}
    else
      nil -> {:error, :not_found}
      error -> error
    end
  end

  def get_verification(%User{}, _id), do: {:error, :forbidden}

  def verification_document(%User{role: :admin} = admin, id, kind) do
    with {:ok, uuid} <- cast_id(id),
         {:ok, field} <- Map.fetch(@documents, kind),
         {user_id, encrypted} when is_binary(encrypted) <-
           Repo.one(
             from v in Verification, where: v.id == ^uuid, select: {v.user_id, field(v, ^field)}
           ),
         {:ok, data} <- Vault.decrypt(encrypted),
         {:ok, content_type} <- Media.image_type(data) do
      Audit.record!(admin, "runner.document_viewed", %{"name" => admin.full_name, "kind" => kind},
        subject_type: "user",
        subject_id: user_id
      )

      {:ok, %{kind: kind, content_type: content_type, data: data}}
    else
      _ -> {:error, :not_found}
    end
  end

  def verification_document(%User{}, _id, _kind), do: {:error, :forbidden}

  def review_verification(%User{role: :admin} = admin, id, decision, reason) do
    with {:ok, uuid} <- cast_id(id),
         {:ok, status, reason} <- review_decision(decision, reason) do
      Repo.transaction(fn ->
        verification =
          Repo.one(
            from v in Verification,
              where: v.id == ^uuid,
              select: struct(v, ^@summary_fields),
              lock: "FOR UPDATE"
          ) || Repo.rollback(:not_found)

        verification =
          verification
          |> Ecto.Changeset.change(
            status: status,
            rejection_reason: reason,
            reviewed_by_id: admin.id,
            reviewed_at: now()
          )
          |> Repo.update!()

        approved = status == :approved
        runner = Repo.get!(User, verification.user_id)
        runner |> Ecto.Changeset.change(is_verified: approved) |> Repo.update!()

        unless approved do
          Repo.update_all(from(p in RunnerProfile, where: p.user_id == ^runner.id),
            set: [is_online: false]
          )
        end

        Audit.record!(
          admin,
          "runner.verification_#{status}",
          %{"name" => admin.full_name, "runner" => runner.full_name},
          subject_type: "user",
          subject_id: runner.id
        )

        Repo.preload(verification, :user)
      end)
    end
  end

  def review_verification(%User{}, _id, _decision, _reason), do: {:error, :forbidden}

  defp review_decision("approved", _reason), do: {:ok, :approved, nil}

  defp review_decision("rejected", reason) when is_binary(reason) do
    reason = String.trim(reason)

    if String.length(reason) in 3..200,
      do: {:ok, :rejected, reason},
      else: {:error, :invalid_review}
  end

  defp review_decision(_decision, _reason), do: {:error, :invalid_review}

  defp summary_for(user_id) do
    Repo.one(
      from v in Verification, where: v.user_id == ^user_id, select: struct(v, ^@summary_fields)
    )
  end

  # Zambian NRC numbers look like 123456/10/1.
  defp normalize_nrc(value) when is_binary(value) do
    digits = String.replace(value, ~r/[\s\/-]/, "")

    case Regex.run(~r/^(\d{6})(\d{2})(\d)$/, digits) do
      [_, a, b, c] -> {:ok, "#{a}/#{b}/#{c}"}
      _ -> {:error, :invalid_nrc}
    end
  end

  defp normalize_nrc(_value), do: {:error, :invalid_nrc}

  defp normalize_vehicle(value) when value in [nil, ""], do: {:ok, nil}
  defp normalize_vehicle(value) when value in @vehicles, do: {:ok, value}
  defp normalize_vehicle(_value), do: {:error, :invalid_vehicle}

  # Trip sharing

  def share_trip(%Task{requester_id: id} = task, %User{id: id} = user) do
    cond do
      not Tasks.active?(task) ->
        {:error, :invalid_transition}

      sharing?(task) ->
        {:ok, task}

      true ->
        token = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

        task
        |> Ecto.Changeset.change(
          share_token: token,
          share_expires_at: DateTime.add(now(), @share_hours * 3600, :second)
        )
        |> Repo.update()
        |> note_share(user, "task.shared")
    end
  end

  def share_trip(_task, _user), do: {:error, :forbidden}

  def stop_sharing(%Task{requester_id: id} = task, %User{id: id} = user) do
    task
    |> Ecto.Changeset.change(share_token: nil, share_expires_at: nil)
    |> Repo.update()
    |> note_share(user, "task.share_stopped")
  end

  def stop_sharing(_task, _user), do: {:error, :forbidden}

  def sharing?(%Task{share_token: token, share_expires_at: %DateTime{} = expires} = task)
      when is_binary(token) do
    Tasks.active?(task) and DateTime.compare(expires, DateTime.utc_now()) == :gt
  end

  def sharing?(_task), do: false

  @doc "The limited view a friend or family member sees from a shared link."
  def shared_trip(token) when is_binary(token) do
    case Repo.get_by(Task, share_token: token) do
      %Task{} = task ->
        if sharing?(task),
          do: {:ok, trip_view(task, task.share_expires_at)},
          else: {:error, :not_found}

      nil ->
        recipient_trip(token)
    end
  end

  # Recipient links stay readable for an hour after the errand ends.
  defp recipient_trip(token) do
    case Repo.get_by(Task, recipient_token: token) do
      %Task{runner_id: runner_id} = task when is_binary(runner_id) ->
        ended_recently =
          task.status in [:completed, :cancelled] and
            DateTime.diff(DateTime.utc_now(), task.updated_at) < 3600

        if Tasks.active?(task) or ended_recently,
          do: {:ok, trip_view(task, nil)},
          else: {:error, :not_found}

      _ ->
        {:error, :not_found}
    end
  end

  defp trip_view(task, expires_at) do
    runner = Repo.get!(User, task.runner_id)
    verification = summary_for(runner.id)

    %{
      title: task.title,
      status: task.status,
      runner_name: runner.full_name |> String.split(" ", trim: true) |> List.first(),
      runner_verified: runner.is_verified,
      vehicle: approved_vehicle(verification),
      pickup: Point.from_coords(task.pickup_lat, task.pickup_lng),
      dropoff: Point.from_coords(task.dropoff_lat, task.dropoff_lng),
      dropoff_address: task.dropoff_address,
      runner_location: if(Tasks.active?(task), do: Geospatial.latest_location(runner.id)),
      expires_at: expires_at
    }
  end

  defp approved_vehicle(%Verification{status: :approved, vehicle: vehicle}), do: vehicle
  defp approved_vehicle(_verification), do: nil

  defp note_share({:ok, task}, user, action) do
    Audit.record!(user, action, %{"name" => user.full_name, "title" => task.title},
      subject_type: "task",
      subject_id: task.id
    )

    {:ok, task}
  end

  defp note_share(other, _user, _action), do: other

  # SOS

  @doc """
  Raises an SOS alert. Location is optional so a missing GPS fix never blocks
  the alert. Pressing again while one is open refreshes it.
  """
  def raise_sos(%User{role: :runner} = runner, params) do
    task_id = sos_task_id(runner, params["task_id"])

    alert =
      Repo.one(
        from a in SosAlert, where: a.runner_id == ^runner.id and a.status == :open, limit: 1
      ) || %SosAlert{runner_id: runner.id}

    point =
      case Point.parse(%{"lat" => params["lat"], "lng" => params["lng"]}) do
        {:ok, point} ->
          point

        _ ->
          Geospatial.latest_location(runner.id) || %{lat: alert.lat, lng: alert.lng}
      end

    {:ok, alert} =
      alert
      |> Ecto.Changeset.change(lat: point.lat, lng: point.lng, task_id: task_id)
      |> Repo.insert_or_update()

    Audit.record!(runner, "runner.sos", %{"name" => runner.full_name},
      subject_type: "user",
      subject_id: runner.id
    )

    {:ok, alert}
  end

  def raise_sos(%User{}, _params), do: {:error, :forbidden}

  def list_sos(%User{role: :admin}) do
    alerts =
      from(a in SosAlert,
        order_by: [asc: a.status, desc: a.updated_at],
        limit: 100,
        preload: [:runner, :task]
      )
      |> Repo.all()

    {:ok, alerts}
  end

  def list_sos(%User{}), do: {:error, :forbidden}

  def resolve_sos(%User{role: :admin} = admin, id) do
    with {:ok, uuid} <- cast_id(id),
         %SosAlert{} = alert <- Repo.get(SosAlert, uuid) do
      alert =
        alert
        |> Ecto.Changeset.change(status: :resolved, resolved_by_id: admin.id, resolved_at: now())
        |> Repo.update!()
        |> Repo.preload([:runner, :task])

      Audit.record!(
        admin,
        "runner.sos_resolved",
        %{"name" => admin.full_name, "runner" => alert.runner.full_name},
        subject_type: "user",
        subject_id: alert.runner_id
      )

      {:ok, alert}
    else
      _ -> {:error, :not_found}
    end
  end

  def resolve_sos(%User{}, _id), do: {:error, :forbidden}

  defp sos_task_id(runner, task_id) do
    active =
      from t in Task,
        where:
          t.runner_id == ^runner.id and t.status in [:assigned, :runner_arrived, :in_progress],
        order_by: [desc: t.updated_at],
        select: t.id

    ids = Repo.all(active)
    if task_id in ids, do: task_id, else: List.first(ids)
  end

  defp cast_id(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> {:ok, uuid}
      :error -> {:error, :not_found}
    end
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
