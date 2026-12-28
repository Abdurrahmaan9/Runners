defmodule RunnersWeb.ErrandKindsTest do
  use RunnersWeb.ConnCase, async: true

  alias Runners.Repo
  alias Runners.Schedules
  alias Runners.Schedules.Schedule
  alias Runners.Tasks
  alias Runners.Tasks.Media
  alias Runners.Tasks.Task

  defp as(user), do: login(build_conn(), user)

  setup do
    %{
      requester: register_user!(%{role: "requester"}),
      runner: register_user!(%{role: "runner"})
    }
  end

  defp arrive(task, runner) do
    {:ok, task} = Tasks.accept_task(task.id, runner)
    {:ok, task} = Tasks.advance_task(task, runner, "runner_arrived")
    task
  end

  defp in_hours(hours) do
    DateTime.utc_now() |> DateTime.add(hours * 3600) |> DateTime.truncate(:second)
  end

  test "shopping receipts must stay within the budget cap", ctx do
    task = create_task!(ctx.requester, %{"budget_cap" => "200"}) |> arrive(ctx.runner)
    {:ok, task} = Tasks.put_proof(task, ctx.runner, "proof_pickup", %{"data" => proof_photo()})
    path = ~p"/api/tasks/#{task.id}/proofs/proof_receipt"

    assert json_response(as(ctx.runner) |> post(path, %{"data" => proof_photo()}), 422)

    over = as(ctx.runner) |> post(path, %{"data" => proof_photo(), "amount_spent" => "250"})
    assert json_response(over, 422)["error"]["code"] == "OVER_BUDGET"

    ok = as(ctx.runner) |> post(path, %{"data" => proof_photo(), "amount_spent" => 180.5})
    assert json_response(ok, 200)["data"]["amount_spent"] == "180.50"
  end

  test "queue-sitting uses one stop and reports the queue", ctx do
    attrs =
      task_attrs(%{
        "task_type" => "queue_sitting",
        "queue_place" => "zra",
        "max_wait_minutes" => 120
      })
      |> Map.drop(["dropoff_address", "dropoff_location"])

    {:ok, task} = Tasks.create_task(ctx.requester, attrs)
    assert task.dropoff_address == task.pickup_address
    assert task.dropoff_lat == task.pickup_lat

    task = arrive(task, ctx.runner)
    task = advance!(task, ctx.runner, "in_progress")

    data =
      (as(ctx.runner)
       |> post(~p"/api/tasks/#{task.id}/queue", %{"queue_ahead" => 7})
       |> json_response(200))["data"]

    assert data["queue_ahead"] == 7

    assert json_response(
             as(ctx.requester) |> post(~p"/api/tasks/#{task.id}/queue", %{"queue_ahead" => 1}),
             403
           )

    {:ok, task} = Tasks.fetch_task(task.id)
    assert {:error, :invalid_handover_pin} = Tasks.advance_task(task, ctx.runner, "completed")
    assert {:ok, _} = Tasks.advance_task(task, ctx.runner, "completed", task.handover_pin)
  end

  test "top-ups hide the account until accepted and finish with a receipt", ctx do
    task =
      create_task!(ctx.requester, %{
        "task_type" => "top_up",
        "topup_kind" => "electricity",
        "topup_account" => "0421 2345 678",
        "topup_amount" => "100"
      })

    assert task.topup_provider == :zesco
    assert task.topup_account == "04212345678"

    [listed] = (as(ctx.runner) |> get(~p"/api/tasks?status=posted") |> json_response(200))["data"]
    assert listed["topup_account"] == "••••678"

    mine = (as(ctx.requester) |> get(~p"/api/tasks/#{task.id}") |> json_response(200))["data"]
    assert mine["topup_account"] == "04212345678"

    task = arrive(task, ctx.runner)
    assert {:error, :proof_required} = Tasks.advance_task(task, ctx.runner, "in_progress")

    {:ok, task} =
      Tasks.put_proof(task, ctx.runner, "proof_receipt", %{
        "data" => proof_photo(),
        "topup_reference" => "1234 5678 9012 3456 7890"
      })

    {:ok, task} = Tasks.advance_task(task, ctx.runner, "in_progress")
    {:ok, task} = Tasks.advance_task(task, ctx.runner, "completed")
    assert task.topup_reference == "1234 5678 9012 3456 7890"

    airtime =
      task_attrs(%{
        "task_type" => "top_up",
        "topup_kind" => "airtime",
        "topup_provider" => "mtn",
        "topup_account" => "0961234567",
        "topup_amount" => "20"
      })

    assert {:ok, %{topup_account: "+260961234567"}} = Tasks.create_task(ctx.requester, airtime)

    assert {:error, _} =
             Tasks.create_task(ctx.requester, Map.put(airtime, "topup_provider", "zesco"))
  end

  test "document runs can ask for a signed copy back", ctx do
    task =
      create_task!(ctx.requester, %{
        "task_type" => "delivery",
        "item_kind" => "document",
        "return_signed" => true,
        "budget_cap" => "50"
      })

    assert task.item_kind == :document and task.return_signed
    assert is_nil(task.budget_cap)
    assert create_task!(ctx.requester, %{"task_type" => "delivery"}).item_kind == :parcel
  end

  test "scheduled errands open to runners shortly before their time", ctx do
    at = in_hours(24)
    task = create_task!(ctx.requester, %{"scheduled_for" => DateTime.to_iso8601(at)})

    assert Tasks.list_tasks(ctx.runner, status: :posted) == []
    refute Tasks.visible?(task, ctx.runner)
    assert {:error, :not_open_yet} = Tasks.accept_task(task.id, ctx.runner)
    assert Schedules.tick() == []

    assert [%Task{id: id}] = Schedules.tick(DateTime.add(at, -3600))
    assert id == task.id
    assert Schedules.tick(DateTime.add(at, -3000)) == []

    past = task_attrs(%{"scheduled_for" => DateTime.to_iso8601(in_hours(-2))})
    assert {:error, %Ecto.Changeset{}} = Tasks.create_task(ctx.requester, past)
  end

  test "repeating errands create the next occurrence and can be paused", ctx do
    at = in_hours(1)

    body =
      task_attrs(%{
        "scheduled_for" => DateTime.to_iso8601(at),
        "repeat" => "weekly",
        "budget_cap" => "300",
        "dropoff_photo" => %{"data" => proof_photo()}
      })

    data = (as(ctx.requester) |> post(~p"/api/tasks", body) |> json_response(201))["data"]
    schedule_id = data["schedule_id"]
    assert schedule_id

    [listed] = (as(ctx.requester) |> get(~p"/api/schedules") |> json_response(200))["data"]
    assert listed["frequency"] == "weekly"
    assert listed["title"] == "Pick up groceries"
    assert json_response(as(ctx.runner) |> get(~p"/api/schedules"), 200)["data"] == []

    next_week = DateTime.add(at, 7 * 86_400)
    assert [repeat] = Schedules.tick(DateTime.add(next_week, -1800))
    assert repeat.scheduled_for == next_week
    assert Decimal.equal?(repeat.budget_cap, 300)
    assert Repo.get_by(Media, task_id: repeat.id, kind: :dropoff_photo)

    paused =
      as(ctx.requester)
      |> patch(~p"/api/schedules/#{schedule_id}", %{"active" => false})
      |> json_response(200)

    refute paused["data"]["active"]
    assert Schedules.tick(DateTime.add(next_week, 7 * 86_400 - 1800)) == []

    assert response(as(ctx.requester) |> delete(~p"/api/schedules/#{schedule_id}"), 204)
    assert Schedules.list(ctx.requester) == []
  end

  test "monthly repeats keep the original day of the month" do
    start = ~U[2027-01-31 08:00:00Z]
    feb = Schedule.following(:monthly, start, start)
    assert feb == ~U[2027-02-28 08:00:00Z]
    assert Schedule.following(:monthly, start, feb) == ~U[2027-03-31 08:00:00Z]
    assert Schedule.following(:biweekly, start, start) == ~U[2027-02-14 08:00:00Z]
  end
end
