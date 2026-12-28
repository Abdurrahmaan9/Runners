defmodule RunnersWeb.TaskContactChannelTest do
  use Runners.DataCase, async: false

  @endpoint RunnersWeb.Endpoint

  import Phoenix.ChannelTest

  alias Runners.Auth.Guardian
  alias Runners.Tasks
  alias RunnersWeb.UserSocket

  defp join_as(user, task) do
    {:ok, token, _} = Guardian.encode_and_sign(user)
    {:ok, socket} = connect(UserSocket, %{"token" => token})
    subscribe_and_join(socket, "task_contact:#{task.id}")
  end

  test "call signaling reaches the other participant" do
    requester = register_user!(%{role: "requester"})
    runner = register_user!(%{role: "runner"})
    task = create_task!(requester)
    {:ok, task} = Tasks.accept_task(task.id, runner)

    RunnersWeb.Endpoint.subscribe("task_dispatch:#{requester.id}")
    {:ok, _, socket} = join_as(runner, task)

    ref = push(socket, "call_invite", %{"call_id" => "c1"})
    assert_reply ref, :ok

    assert_receive %Phoenix.Socket.Broadcast{event: "incoming_call", payload: payload}
    assert payload.call_id == "c1"
    refute inspect(payload) =~ runner.phone_number

    ref = push(socket, "call_offer", %{"call_id" => "c1", "sdp" => "v=0", "type" => "offer"})
    assert_reply ref, :ok
    assert_broadcast "call_offer", %{"sdp" => "v=0", "call_id" => "c1"}
  end

  test "outsiders cannot join" do
    requester = register_user!(%{role: "requester"})
    runner = register_user!(%{role: "runner"})
    outsider = register_user!(%{role: "runner"})
    task = create_task!(requester)
    {:ok, task} = Tasks.accept_task(task.id, runner)

    assert {:error, %{code: "FORBIDDEN"}} = join_as(outsider, task)
  end
end
