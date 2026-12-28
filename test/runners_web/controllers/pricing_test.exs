defmodule RunnersWeb.PricingTest do
  use RunnersWeb.ConnCase, async: true

  alias Runners.Pricing
  alias Runners.Pricing.PriceOffer
  alias Runners.Repo
  alias Runners.Schedules
  alias Runners.Tasks
  alias Runners.Tasks.Task

  defp as(user), do: login(build_conn(), user)

  setup do
    %{
      requester: register_user!(%{role: "requester"}),
      runner: register_user!(%{role: "runner", full_name: "Joseph"})
    }
  end

  defp fixed_attrs(overrides \\ %{}) do
    task_attrs(Map.put(overrides, "pricing_mode", "fixed")) |> Map.delete("estimated_cost")
  end

  defp offer_task(requester) do
    create_task!(requester, %{"pricing_mode" => "offer", "estimated_cost" => "60"})
  end

  test "the fixed price depends on the task type and distance", ctx do
    data =
      (as(ctx.requester)
       |> post(~p"/api/pricing/quote", fixed_attrs(%{"task_type" => "delivery"}))
       |> json_response(200))["data"]

    assert data["distance_km"] == 9.5
    assert data["price"] == "70.00"
    assert data["min_offer"] == "35.00"
    assert data["max_offer"] == "210.00"

    {:ok, task} = Tasks.create_task(ctx.requester, fixed_attrs())
    assert task.pricing_mode == :fixed
    assert Decimal.equal?(task.estimated_cost, 80)

    {:ok, top_up} =
      Tasks.create_task(
        ctx.requester,
        fixed_attrs(%{
          "task_type" => "top_up",
          "topup_kind" => "electricity",
          "topup_account" => "1234567890",
          "topup_amount" => "50"
        })
      )

    assert Decimal.equal?(top_up.estimated_cost, 15)
    assert top_up.distance_km == nil

    queue = Pricing.price_for(%Task{task_type: :queue_sitting, max_wait_minutes: 180})
    assert Decimal.equal?(queue.price, 80)
  end

  test "a stale fixed price is refused", ctx do
    attrs = Map.put(fixed_attrs(), "estimated_cost", "50")
    conn = as(ctx.requester) |> post(~p"/api/tasks", attrs)
    assert json_response(conn, 409)["error"]["code"] == "PRICE_CHANGED"
  end

  test "offers must stay within range", ctx do
    attrs = task_attrs(%{"pricing_mode" => "offer", "estimated_cost" => "10"})
    assert json_response(as(ctx.requester) |> post(~p"/api/tasks", attrs), 422)
    assert offer_task(ctx.requester).pricing_mode == :offer
  end

  test "a requester accepts a runner's counter offer", ctx do
    task = offer_task(ctx.requester)
    other = register_user!(%{role: "runner"})
    path = ~p"/api/tasks/#{task.id}/offers"

    low = as(ctx.runner) |> post(path, %{"amount" => "50"})
    assert json_response(low, 422)["error"]["code"] == "INVALID_COUNTER"

    mine = (as(ctx.runner) |> post(path, %{"amount" => "75"}) |> json_response(200))["data"]
    assert [%{"id" => offer_id, "amount" => "75.00"}] = mine["price_offers"]

    assert json_response(as(other) |> post(path, %{"amount" => "90"}), 200)

    seen = (as(other) |> get(~p"/api/tasks/#{task.id}") |> json_response(200))["data"]
    assert [%{"amount" => "90.00"}] = seen["price_offers"]

    all = (as(ctx.requester) |> get(~p"/api/tasks/#{task.id}") |> json_response(200))["data"]
    assert length(all["price_offers"]) == 2

    accept = ~p"/api/tasks/#{task.id}/offers/#{offer_id}/accept"
    assert json_response(as(other) |> post(accept, %{}), 403)

    stale = as(ctx.requester) |> post(accept, %{"amount" => "70"})
    assert json_response(stale, 409)["error"]["code"] == "PRICE_CHANGED"

    done = (as(ctx.requester) |> post(accept, %{"amount" => "75"}) |> json_response(200))["data"]
    assert done["status"] == "assigned"
    assert done["runner_id"] == ctx.runner.id
    assert done["estimated_cost"] == "75.00"
    assert done["price_offers"] == []
    assert Repo.get_by!(PriceOffer, runner_id: other.id).status == :closed
  end

  test "counter offers can be declined, expire, and only apply to offers", ctx do
    task = offer_task(ctx.requester)
    {:ok, _, offer} = Tasks.counter_offer(task, ctx.runner, "80")

    path = ~p"/api/tasks/#{task.id}/offers/#{offer.id}"
    data = (as(ctx.requester) |> delete(path) |> json_response(200))["data"]
    assert data["price_offers"] == []

    {:ok, _, offer} = Tasks.counter_offer(task, ctx.runner, "80")
    past = DateTime.utc_now() |> DateTime.add(-60) |> DateTime.truncate(:second)
    offer |> Ecto.Changeset.change(expires_at: past) |> Repo.update!()
    assert {:error, :offer_gone} = Tasks.accept_offer(task, ctx.requester, offer.id, nil)

    {:ok, fixed} = Tasks.create_task(ctx.requester, fixed_attrs())
    assert {:error, :not_negotiable} = Tasks.counter_offer(fixed, ctx.runner, "100")

    unverified = register_user!(%{role: "runner", verified: false})
    assert {:error, :verification_required} = Tasks.counter_offer(task, unverified, "80")
  end

  test "changing the offer clears counters and blocks a stale accept", ctx do
    task = offer_task(ctx.requester)
    {:ok, task, _} = Tasks.counter_offer(task, ctx.runner, "80")

    {:ok, task} =
      Tasks.update_task(task, ctx.requester, %{
        "pricing_mode" => "offer",
        "estimated_cost" => "50"
      })

    assert task.price_offers == []

    stale = as(ctx.runner) |> post(~p"/api/tasks/#{task.id}/accept", %{"price" => "60"})
    assert json_response(stale, 409)["error"]["code"] == "PRICE_CHANGED"

    ok = as(ctx.runner) |> post(~p"/api/tasks/#{task.id}/accept", %{"price" => "50.00"})
    assert json_response(ok, 200)["data"]["status"] == "assigned"
  end

  test "the requester can tip once after completion", ctx do
    task = offer_task(ctx.requester)
    {:ok, task} = Tasks.accept_task(task.id, ctx.runner)
    path = ~p"/api/tasks/#{task.id}/tip"
    assert json_response(as(ctx.requester) |> post(path, %{"amount" => "10"}), 409)

    {:ok, task} = Tasks.advance_task(task, ctx.runner, "runner_arrived")
    task = task |> advance!(ctx.runner, "in_progress") |> advance!(ctx.runner, "completed")

    assert json_response(as(ctx.runner) |> post(path, %{"amount" => "10"}), 403)
    assert json_response(as(ctx.requester) |> post(path, %{"amount" => "900"}), 422)

    data = (as(ctx.requester) |> post(path, %{"amount" => "10"}) |> json_response(200))["data"]
    assert data["tip_amount"] == "10.00"

    again = as(ctx.requester) |> post(path, %{"amount" => "10"})
    assert json_response(again, 409)["error"]["code"] == "ALREADY_TIPPED"

    seen = (as(ctx.runner) |> get(~p"/api/tasks/#{task.id}") |> json_response(200))["data"]
    assert seen["tip_amount"] == "10.00"
  end

  test "repeating errands keep their pricing", ctx do
    attrs = Map.put(fixed_attrs(), "repeat", "daily")
    {:ok, task} = Tasks.create_task(ctx.requester, attrs)

    [next] = Schedules.tick(DateTime.add(task.scheduled_for, 23 * 3600))
    assert next.pricing_mode == :fixed
    assert Decimal.equal?(next.estimated_cost, task.estimated_cost)
  end
end
