defmodule RunnersWeb.GuidanceContactTest do
  use RunnersWeb.ConnCase, async: true

  alias Runners.Tasks

  @jpeg <<0xFF, 0xD8, 0xFF, 0xE0, 0, 16, "JFIF">>
  @m4a <<0, 0, 0, 24, "ftypM4A ", 0, 0, 0, 0>>

  defp photo, do: %{"data" => Base.encode64(@jpeg)}
  defp voice, do: %{"data" => Base.encode64(@m4a), "duration_seconds" => 12}

  test "landmarks, photo, and voice note are saved with the task", %{conn: conn} do
    requester = register_user!(%{role: "requester"})
    runner = register_user!(%{role: "runner"})

    attrs =
      task_attrs(%{
        "description" => "",
        "pickup_landmark" => "  near the Shoprite ",
        "dropoff_landmark" => "blue gate, ask for Mr Banda",
        "dropoff_photo" => photo(),
        "voice_note" => voice()
      })

    conn = conn |> login(requester) |> post(~p"/api/tasks", attrs)
    data = json_response(conn, 201)["data"]
    id = data["id"]

    assert data["description"] == ""
    assert data["pickup_landmark"] == "near the Shoprite"
    assert data["dropoff_landmark"] == "blue gate, ask for Mr Banda"
    assert data["dropoff_photo_version"]
    assert data["voice_note_seconds"] == 12

    conn = build_conn() |> login(runner) |> get(~p"/api/tasks/#{id}/media/dropoff_photo")
    assert json_response(conn, 403)

    {:ok, _task} = Tasks.accept_task(id, runner)

    conn = build_conn() |> login(runner) |> get(~p"/api/tasks/#{id}/media/dropoff_photo")
    media = json_response(conn, 200)["data"]
    assert media["content_type"] == "image/jpeg"
    assert Base.decode64!(media["data"]) == @jpeg

    conn = build_conn() |> login(runner) |> get(~p"/api/tasks/#{id}/media/voice_note")
    assert json_response(conn, 200)["data"]["content_type"] == "audio/mp4"
  end

  test "updating can remove media and invalid media is rejected", %{conn: conn} do
    requester = register_user!(%{role: "requester"})
    task = create_task!(requester, %{"dropoff_photo" => photo()})

    conn = conn |> login(requester) |> patch(~p"/api/tasks/#{task.id}", %{"dropoff_photo" => nil})
    assert json_response(conn, 200)["data"]["dropoff_photo_version"] == nil

    conn = build_conn() |> login(requester) |> get(~p"/api/tasks/#{task.id}/media/dropoff_photo")
    assert json_response(conn, 404)

    bad = task_attrs(%{"dropoff_photo" => %{"data" => Base.encode64("not an image")}})
    conn = build_conn() |> login(requester) |> post(~p"/api/tasks", bad)
    assert json_response(conn, 422)
  end

  test "participants chat without seeing real phone numbers", %{conn: conn} do
    requester = register_user!(%{role: "requester", phone_number: "+260971234567"})
    runner = register_user!(%{role: "runner"})
    outsider = register_user!(%{role: "runner"})
    task = create_task!(requester)
    {:ok, task} = Tasks.accept_task(task.id, runner)

    conn = conn |> login(runner) |> get(~p"/api/tasks/#{task.id}/contact")
    body = response(conn, 200)
    refute body =~ "971234567"
    assert json_response(conn, 200)["data"]["masked_phone"] == "+260 •• ••• ••67"

    conn =
      build_conn()
      |> login(runner)
      |> post(~p"/api/tasks/#{task.id}/messages", %{"body" => " I'm at the gate "})

    assert json_response(conn, 201)["data"]["body"] == "I'm at the gate"

    conn = build_conn() |> login(requester) |> get(~p"/api/tasks/#{task.id}/messages")
    assert [%{"body" => "I'm at the gate"}] = json_response(conn, 200)["data"]

    conn = build_conn() |> login(outsider) |> get(~p"/api/tasks/#{task.id}/messages")
    assert json_response(conn, 403)

    {:ok, _task} = Tasks.cancel_task(task, requester)

    conn =
      build_conn()
      |> login(runner)
      |> post(~p"/api/tasks/#{task.id}/messages", %{"body" => "hello"})

    assert json_response(conn, 409)
  end
end
