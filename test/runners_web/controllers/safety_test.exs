defmodule RunnersWeb.SafetyTest do
  use RunnersWeb.ConnCase, async: true

  alias Runners.Accounts
  alias Runners.Geospatial
  alias Runners.Repo
  alias Runners.Safety.Verification
  alias Runners.Tasks

  defp as(user), do: login(build_conn(), user)

  defp setup_task do
    requester = register_user!(%{role: "requester"})
    runner = register_user!(%{role: "runner", full_name: "Joseph Phiri"})
    task = create_task!(requester)
    {:ok, task} = Tasks.accept_task(task.id, runner)
    %{requester: requester, runner: runner, task: task}
  end

  defp documents(overrides \\ %{}) do
    Map.merge(
      %{
        "nrc_number" => "123456/10/1",
        "nrc_front" => proof_photo(),
        "nrc_back" => proof_photo(),
        "selfie" => proof_photo(),
        "vehicle" => "motorbike"
      },
      overrides
    )
  end

  test "completion needs photo proofs and the requester's handover code" do
    %{requester: requester, runner: runner, task: task} = setup_task()
    id = task.id
    {:ok, _task} = Tasks.advance_task(task, runner, "runner_arrived")

    conn = as(runner) |> post(~p"/api/tasks/#{id}/status", %{"status" => "in_progress"})
    assert json_response(conn, 409)["error"]["code"] == "PROOF_REQUIRED"

    conn =
      as(requester) |> post(~p"/api/tasks/#{id}/proofs/proof_pickup", %{"data" => proof_photo()})

    assert json_response(conn, 403)

    conn =
      as(runner) |> post(~p"/api/tasks/#{id}/proofs/proof_pickup", %{"data" => proof_photo()})

    assert json_response(conn, 200)["data"]["proof_pickup_version"]

    conn = as(runner) |> post(~p"/api/tasks/#{id}/status", %{"status" => "in_progress"})
    assert json_response(conn, 409)["error"]["code"] == "PROOF_REQUIRED"

    conn =
      as(runner) |> post(~p"/api/tasks/#{id}/proofs/proof_receipt", %{"data" => proof_photo()})

    assert json_response(conn, 200)

    conn = as(runner) |> post(~p"/api/tasks/#{id}/status", %{"status" => "in_progress"})
    data = json_response(conn, 200)["data"]
    refute Map.has_key?(data, "handover_pin")
    assert data["runner"]["is_verified"]

    conn =
      as(runner) |> post(~p"/api/tasks/#{id}/proofs/proof_dropoff", %{"data" => proof_photo()})

    assert json_response(conn, 200)

    assert json_response(as(runner) |> get(~p"/api/tasks/#{id}/handover"), 403)

    pin =
      (as(requester) |> get(~p"/api/tasks/#{id}/handover") |> json_response(200))["data"]["pin"]

    assert pin =~ ~r/^\d{4}$/

    wrong = if pin == "0000", do: "1111", else: "0000"

    for _ <- 1..5 do
      conn =
        as(runner)
        |> post(~p"/api/tasks/#{id}/status", %{"status" => "completed", "handover_pin" => wrong})

      assert json_response(conn, 422)["error"]["code"] == "INVALID_HANDOVER_PIN"
    end

    conn =
      as(runner)
      |> post(~p"/api/tasks/#{id}/status", %{"status" => "completed", "handover_pin" => pin})

    assert json_response(conn, 429)["error"]["code"] == "HANDOVER_LOCKED"

    conn = as(requester) |> post(~p"/api/tasks/#{id}/handover/reset")
    pin = json_response(conn, 200)["data"]["pin"]

    conn =
      as(runner)
      |> post(~p"/api/tasks/#{id}/status", %{"status" => "completed", "handover_pin" => pin})

    assert json_response(conn, 200)["data"]["status"] == "completed"
  end

  test "runners must be verified before going online or accepting" do
    admin = register_user!(%{role: "admin"})
    runner = register_user!(%{role: "runner", verified: false})
    task = create_task!(register_user!())

    assert Accounts.set_online_status(runner, true) == {:error, :verification_required}
    assert Tasks.accept_task(task.id, runner) == {:error, :verification_required}

    conn = as(runner) |> get(~p"/api/runners/me/verification")
    assert json_response(conn, 200)["data"]["status"] == "none"

    conn =
      as(runner) |> post(~p"/api/runners/me/verification", documents(%{"nrc_number" => "12"}))

    assert json_response(conn, 422)

    conn = as(runner) |> post(~p"/api/runners/me/verification", documents())
    %{"id" => id, "status" => "pending"} = json_response(conn, 201)["data"]

    stored = Repo.get!(Verification, id)
    refute stored.nrc_number =~ "123456"
    refute stored.selfie == Base.decode64!(proof_photo())

    assert json_response(as(runner) |> get(~p"/api/admin/verifications"), 403)

    [listed] = (as(admin) |> get(~p"/api/admin/verifications") |> json_response(200))["data"]
    assert listed["id"] == id
    refute Map.has_key?(listed, "nrc_number")

    conn = as(admin) |> get(~p"/api/admin/verifications/#{id}")
    assert json_response(conn, 200)["data"]["nrc_number"] == "123456/10/1"

    conn = as(admin) |> get(~p"/api/admin/verifications/#{id}/documents/selfie")
    assert json_response(conn, 200)["data"]["data"] == proof_photo()

    conn =
      as(admin)
      |> post(~p"/api/admin/verifications/#{id}/review", %{
        "status" => "rejected",
        "reason" => "Selfie is blurry"
      })

    assert json_response(conn, 200)["data"]["rejection_reason"] == "Selfie is blurry"

    conn = as(runner) |> post(~p"/api/runners/me/verification", documents())
    assert json_response(conn, 201)["data"]["status"] == "pending"

    conn = as(admin) |> post(~p"/api/admin/verifications/#{id}/review", %{"status" => "approved"})
    assert json_response(conn, 200)["data"]["status"] == "approved"

    runner = Accounts.get_user!(runner.id)
    assert runner.is_verified
    assert {:ok, _} = Accounts.set_online_status(runner, true)
  end

  test "a shared trip link works only while the errand is active" do
    %{requester: requester, runner: runner, task: task} = setup_task()
    {:ok, _} = Geospatial.record_location(runner, -15.4, 28.3, require_online: false)

    assert json_response(as(runner) |> post(~p"/api/tasks/#{task.id}/share"), 403)

    conn = as(requester) |> post(~p"/api/tasks/#{task.id}/share")
    "/track/" <> token = path = json_response(conn, 200)["data"]["path"]

    page = build_conn() |> get(path)
    assert html_response(page, 200) =~ "Live tracking"

    trip = (build_conn() |> get(~p"/api/share/#{token}") |> json_response(200))["data"]
    assert trip["runner_name"] == "Joseph"
    assert trip["runner_location"]["lat"] == -15.4
    refute Map.has_key?(trip, "requester")
    refute Map.has_key?(trip, "handover_pin")

    assert response(as(requester) |> delete(~p"/api/tasks/#{task.id}/share"), 204)
    assert json_response(build_conn() |> get(~p"/api/share/#{token}"), 404)

    conn = as(requester) |> post(~p"/api/tasks/#{task.id}/share")
    "/track/" <> token = json_response(conn, 200)["data"]["path"]
    {:ok, task} = Tasks.fetch_task(task.id)
    {:ok, _} = Tasks.cancel_task(task, requester)
    assert json_response(build_conn() |> get(~p"/api/share/#{token}"), 404)
  end

  test "runners raise SOS alerts and admins resolve them" do
    admin = register_user!(%{role: "admin"})
    %{requester: requester, runner: runner, task: task} = setup_task()

    assert json_response(as(requester) |> post(~p"/api/runners/me/sos", %{}), 403)

    conn = as(runner) |> post(~p"/api/runners/me/sos", %{"lat" => -15.4, "lng" => 28.3})
    %{"id" => id} = json_response(conn, 201)["data"]

    conn = as(runner) |> post(~p"/api/runners/me/sos", %{})
    assert json_response(conn, 201)["data"]["id"] == id

    [alert] = (as(admin) |> get(~p"/api/admin/sos") |> json_response(200))["data"]
    assert alert["task"]["id"] == task.id
    assert alert["runner"]["phone_number"] == runner.phone_number

    conn = as(admin) |> post(~p"/api/admin/sos/#{id}/resolve")
    assert json_response(conn, 200)["data"]["status"] == "resolved"
  end
end
