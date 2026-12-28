defmodule RunnersWeb.LowDataTest do
  use RunnersWeb.ConnCase, async: true

  alias Runners.Geospatial
  alias Runners.Geospatial.LocationPing
  alias Runners.Recipients
  alias Runners.Recipients.Update
  alias Runners.Repo
  alias Runners.Tasks

  defp as(user), do: login(build_conn(), user)

  defp setup_task(attrs \\ %{}) do
    requester = register_user!(%{role: "requester", full_name: "Amina Banda"})
    runner = register_user!(%{role: "runner", full_name: "Joseph Phiri"})
    task = create_task!(requester, attrs)
    %{requester: requester, runner: runner, task: task}
  end

  test "recipients get a WhatsApp update with a tracking link for each step" do
    %{requester: requester, runner: runner, task: task} =
      setup_task(%{
        "recipient_name" => "Mary",
        "recipient_phone" => "0971234567",
        "recipient_channel" => "whatsapp"
      })

    refute_received {:message, _, _, _}
    {:ok, task} = Tasks.accept_task(task.id, runner)
    assert_received {:message, :whatsapp, "+260971234567", body}
    assert body =~ "/track/#{task.recipient_token}"

    Recipients.notify(task)
    refute_received {:message, _, _, _}

    trip =
      (build_conn() |> get(~p"/api/share/#{task.recipient_token}") |> json_response(200))["data"]

    assert trip["status"] == "assigned"

    {:ok, task} = Tasks.advance_task(task, runner, "runner_arrived")
    assert_received {:message, :whatsapp, _, _}
    task = advance!(task, runner, "in_progress")
    assert_received {:message, :whatsapp, _, body}
    assert body =~ task.handover_pin

    data = (as(runner) |> get(~p"/api/tasks/#{task.id}") |> json_response(200))["data"]
    assert data["has_recipient"]
    refute Map.has_key?(data, "recipient_phone")
    assert json_response(as(runner) |> get(~p"/api/tasks/#{task.id}/recipient"), 403)

    details =
      (as(requester)
       |> get(~p"/api/tasks/#{task.id}/recipient")
       |> json_response(200))["data"][
        "recipient"
      ]

    assert details["phone"] == "+260971234567"
    assert length(details["updates"]) == 3
    assert Enum.all?(details["updates"], &(&1["state"] == "sent"))

    task = advance!(task, runner, "completed")
    assert_received {:message, :whatsapp, _, done}
    assert done =~ "delivered"

    trip =
      (build_conn() |> get(~p"/api/share/#{task.recipient_token}") |> json_response(200))["data"]

    assert trip["status"] == "completed"
    assert is_nil(trip["runner_location"])
  end

  @tag :capture_log
  test "a requester can add a recipient later and failures are retried" do
    %{requester: requester, runner: runner, task: task} = setup_task()
    {:ok, task} = Tasks.accept_task(task.id, runner)

    conn =
      as(requester)
      |> patch(~p"/api/tasks/#{task.id}/recipient", %{"recipient_phone" => "12"})

    assert json_response(conn, 422)

    Process.put(:fake_messaging_result, {:error, {:http, 503}})

    conn =
      as(requester)
      |> patch(~p"/api/tasks/#{task.id}/recipient", %{"recipient_phone" => "961234567"})

    assert json_response(conn, 200)["data"]["recipient"]["channel"] == "sms"
    assert %Update{state: :failed, attempts: 3} = Repo.get_by!(Update, task_id: task.id)

    conn =
      as(requester)
      |> patch(~p"/api/tasks/#{task.id}/recipient", %{"recipient_phone" => nil})

    assert json_response(conn, 200)["data"]["recipient"] == nil
  end

  test "replayed status changes and proofs are applied once" do
    %{runner: runner, task: task} = setup_task()
    {:ok, task} = Tasks.accept_task(task.id, runner)
    path = ~p"/api/tasks/#{task.id}/status"

    assert json_response(as(runner) |> post(path, %{"status" => "runner_arrived"}), 200)
    assert json_response(as(runner) |> post(path, %{"status" => "runner_arrived"}), 409)

    conn = as(runner) |> post(path, %{"status" => "runner_arrived", "replay" => true})
    assert json_response(conn, 200)["data"]["status"] == "runner_arrived"

    proof = ~p"/api/tasks/#{task.id}/proofs/proof_pickup"
    first = (as(runner) |> post(proof, %{"data" => proof_photo()}) |> json_response(200))["data"]
    again = (as(runner) |> post(proof, %{"data" => proof_photo()}) |> json_response(200))["data"]
    assert first["proof_pickup_version"] == again["proof_pickup_version"]
  end

  test "queued GPS pings are stored as a trail and move the runner" do
    %{runner: runner, task: task} = setup_task()
    {:ok, task} = Tasks.accept_task(task.id, runner)
    now = DateTime.utc_now()

    pings = [
      %{
        "lat" => -15.40,
        "lng" => 28.30,
        "task_id" => task.id,
        "recorded_at" => now |> DateTime.add(-60) |> DateTime.to_iso8601()
      },
      %{
        "lat" => -15.41,
        "lng" => 28.31,
        "task_id" => task.id,
        "recorded_at" => now |> DateTime.add(-30) |> DateTime.to_iso8601()
      },
      %{"lat" => 500, "lng" => 0, "recorded_at" => DateTime.to_iso8601(now)}
    ]

    RunnersWeb.Endpoint.subscribe("task_tracking:#{task.id}")
    conn = as(runner) |> post(~p"/api/runners/me/locations", %{"pings" => pings})
    assert json_response(conn, 200)["data"] == %{"accepted" => 2, "stored" => 2}
    assert_receive %Phoenix.Socket.Broadcast{event: "runner_location", payload: %{lat: -15.41}}
    assert Geospatial.latest_location(runner.id).lat == -15.41

    conn = as(runner) |> post(~p"/api/runners/me/locations", %{"pings" => pings})
    assert json_response(conn, 200)["data"]["stored"] == 0
    assert Repo.aggregate(LocationPing, :count) == 2
  end
end
