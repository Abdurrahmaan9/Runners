defmodule RunnersWeb.SafetyController do
  use RunnersWeb, :controller

  alias Runners.Auth.Guardian
  alias Runners.Geospatial.Point
  alias Runners.Safety
  alias Runners.Tasks
  alias RunnersWeb.Realtime

  action_fallback RunnersWeb.FallbackController

  def my_verification(conn, _params) do
    user = current_user(conn)

    with {:ok, verification} <- Safety.my_verification(user) do
      json(conn, %{data: my_data(user, verification)})
    end
  end

  def submit_verification(conn, params) do
    user = current_user(conn)

    with {:ok, verification} <- Safety.submit_verification(user, params) do
      conn
      |> put_status(:created)
      |> json(%{data: my_data(user, verification)})
    end
  end

  def verifications(conn, _params) do
    with {:ok, list} <- Safety.list_verifications(current_user(conn)) do
      json(conn, %{data: Enum.map(list, &verification_data/1)})
    end
  end

  def verification(conn, %{"id" => id}) do
    with {:ok, verification, nrc} <- Safety.get_verification(current_user(conn), id) do
      conn
      |> no_store()
      |> json(%{data: Map.put(verification_data(verification), :nrc_number, nrc)})
    end
  end

  def document(conn, %{"id" => id, "kind" => kind}) do
    with {:ok, doc} <- Safety.verification_document(current_user(conn), id, kind) do
      conn
      |> no_store()
      |> json(%{
        data: %{kind: doc.kind, content_type: doc.content_type, data: Base.encode64(doc.data)}
      })
    end
  end

  def review(conn, %{"id" => id} = params) do
    with {:ok, verification} <-
           Safety.review_verification(current_user(conn), id, params["status"], params["reason"]) do
      json(conn, %{data: verification_data(verification)})
    end
  end

  def share(conn, %{"id" => id}) do
    with {:ok, task} <- Tasks.fetch_task(id),
         {:ok, task} <- Safety.share_trip(task, current_user(conn)) do
      Realtime.broadcast_task_updated(task, quiet: true)

      conn
      |> no_store()
      |> json(%{data: %{path: "/track/#{task.share_token}", expires_at: task.share_expires_at}})
    end
  end

  def stop_sharing(conn, %{"id" => id}) do
    with {:ok, task} <- Tasks.fetch_task(id),
         {:ok, task} <- Safety.stop_sharing(task, current_user(conn)) do
      Realtime.broadcast_task_updated(task, quiet: true)
      send_resp(conn, :no_content, "")
    end
  end

  def shared(conn, %{"token" => token}) do
    with {:ok, trip} <- Safety.shared_trip(token) do
      conn
      |> no_store()
      |> json(%{data: trip})
    end
  end

  def track_page(conn, _params) do
    nonce = 16 |> :crypto.strong_rand_bytes() |> Base.encode64()

    csp =
      "default-src 'none'; script-src 'nonce-#{nonce}' https://unpkg.com; " <>
        "style-src 'unsafe-inline' https://unpkg.com; " <>
        "img-src data: https://tile.openstreetmap.org https://unpkg.com; " <>
        "connect-src 'self'; frame-ancestors 'none'; base-uri 'none'"

    conn
    |> no_store()
    |> put_resp_header("content-security-policy", csp)
    |> put_resp_header("referrer-policy", "strict-origin")
    |> put_resp_header("x-robots-tag", "noindex, nofollow")
    |> put_resp_content_type("text/html")
    |> send_resp(200, RunnersWeb.TrackPage.render(nonce))
  end

  def sos(conn, params) do
    with {:ok, alert} <- Safety.raise_sos(current_user(conn), params) do
      conn
      |> put_status(:created)
      |> json(%{data: alert_data(alert)})
    end
  end

  def alerts(conn, _params) do
    with {:ok, alerts} <- Safety.list_sos(current_user(conn)) do
      json(conn, %{data: Enum.map(alerts, &alert_data/1)})
    end
  end

  def resolve(conn, %{"id" => id}) do
    with {:ok, alert} <- Safety.resolve_sos(current_user(conn), id) do
      json(conn, %{data: alert_data(alert)})
    end
  end

  defp my_data(user, nil) do
    %{status: if(user.is_verified, do: :approved, else: :none)}
  end

  defp my_data(_user, verification), do: verification_data(verification)

  defp verification_data(v) do
    %{
      id: v.id,
      status: v.status,
      vehicle: v.vehicle,
      rejection_reason: v.rejection_reason,
      reviewed_at: v.reviewed_at,
      submitted_at: v.updated_at,
      runner: person(v.user)
    }
  end

  defp alert_data(a) do
    task =
      case a.task do
        %{id: id, title: title} -> %{id: id, title: title}
        _ -> nil
      end

    %{
      id: a.id,
      status: a.status,
      location: Point.from_coords(a.lat, a.lng),
      runner: person(a.runner),
      task: task,
      inserted_at: a.inserted_at,
      updated_at: a.updated_at,
      resolved_at: a.resolved_at
    }
  end

  defp person(%Runners.Accounts.User{} = user) do
    %{id: user.id, full_name: user.full_name, phone_number: user.phone_number}
  end

  defp person(_), do: nil

  defp no_store(conn), do: put_resp_header(conn, "cache-control", "no-store")

  defp current_user(conn), do: Guardian.Plug.current_resource(conn)
end
