defmodule RunnersWeb.GrowthTest do
  use RunnersWeb.ConnCase, async: true

  alias Runners.Accounts
  alias Runners.Growth
  alias Runners.Repo
  alias Runners.Tasks
  alias Runners.Tasks.Task

  defp as(user), do: login(build_conn(), user)
  defp data(conn, status \\ 200), do: json_response(conn, status)["data"]

  setup do
    %{
      requester: register_user!(%{role: "requester", full_name: "Amina Banda"}),
      runner: register_user!(%{role: "runner", full_name: "Joseph Phiri"})
    }
  end

  defp finish(requester, runner, attrs \\ %{}) do
    task = create_task!(requester, attrs)
    {:ok, task} = Tasks.accept_task(task.id, runner)
    {:ok, task} = Tasks.advance_task(task, runner, "runner_arrived")
    task |> advance!(runner, "in_progress") |> advance!(runner, "completed")
  end

  defp signup(extra) do
    Accounts.register_user(
      Map.merge(
        %{
          "phone_number" => unique_phone(),
          "password" => "password123",
          "full_name" => "New Person",
          "role" => "requester"
        },
        extra
      )
    )
  end

  test "earnings add up today's and this week's errands and tips", ctx do
    task = finish(ctx.requester, ctx.runner)
    assert task.completed_at
    {:ok, _} = Tasks.tip(task, ctx.requester, "10")

    old = finish(ctx.requester, ctx.runner)
    long_ago = DateTime.add(old.completed_at, -20 * 86_400)
    old |> Ecto.Changeset.change(completed_at: long_ago) |> Repo.update!()

    earnings = data(as(ctx.runner) |> get(~p"/api/runners/me/earnings"))
    assert earnings["today"]["total"] == "85.00"
    assert earnings["today"]["tips"] == "10.00"
    assert earnings["week"]["errands"] == 1
    assert length(earnings["days"]) == 7
    assert [%{"id" => id}] = earnings["recent"]
    assert id == task.id

    assert json_response(as(ctx.requester) |> get(~p"/api/runners/me/earnings"), 403)
  end

  test "earnings weeks start on Monday in Lusaka", ctx do
    task = finish(ctx.requester, ctx.runner)
    # Sunday 23:30 UTC is Monday 01:30 in Lusaka.
    at = ~U[2026-12-27 23:30:00Z]
    task |> Ecto.Changeset.change(completed_at: at) |> Repo.update!()

    {:ok, earnings} = Growth.earnings(ctx.runner, ~U[2026-12-28 08:00:00Z])
    assert earnings.today.errands == 1
    assert earnings.week.errands == 1
  end

  test "busy areas group nearby errands", ctx do
    create_task!(ctx.requester)
    create_task!(ctx.requester)
    create_task!(ctx.requester, %{"pickup_location" => %{"lat" => -15.45, "lng" => 28.30}})
    create_task!(ctx.requester, %{"pickup_location" => %{"lat" => -12.8, "lng" => 28.2}})

    %{"areas" => areas} =
      data(as(ctx.runner) |> get(~p"/api/runners/me/busy-areas?lat=-15.41&lng=28.28"))

    assert [%{"errands" => 2, "open" => 2, "heat" => 1.0} = top, %{"errands" => 1}] = areas
    refute Map.has_key?(top, "pickup_address")
    assert json_response(as(ctx.requester) |> get(~p"/api/runners/me/busy-areas"), 403)
  end

  test "student runners are shown and see matching errands first", ctx do
    path = ~p"/api/runners/me/community"
    assert json_response(as(ctx.runner) |> patch(path, %{"runner_kind" => "student"}), 422)

    user =
      data(
        as(ctx.runner)
        |> patch(path, %{
          "runner_kind" => "student",
          "runner_group" => "UNZA",
          "availability" => ["evenings", "weekends"]
        })
      )

    assert user["runner_group"] == "UNZA"
    runner = Accounts.get_user(ctx.runner.id)

    wanted = create_task!(ctx.requester, %{"preferred_runner_kind" => "student"})
    other = create_task!(ctx.requester)
    later = DateTime.add(other.inserted_at, 60)
    other |> Ecto.Changeset.change(inserted_at: later) |> Repo.update!()

    assert [%Task{id: first} | _] = Tasks.list_tasks(runner, status: :posted)
    assert first == wanted.id

    {:ok, task} = Tasks.accept_task(wanted.id, runner)
    shown = data(as(ctx.requester) |> get(~p"/api/tasks/#{task.id}"))
    assert shown["runner"]["runner_kind"] == "student"
    assert shown["runner"]["runner_group"] == "UNZA"
  end

  test "referrals reward both sides after the first errand", ctx do
    %{"code" => code} = data(as(ctx.requester) |> get(~p"/api/me/referrals"))
    assert String.length(code) == 6

    assert {:error, :invalid_referral} = signup(%{"referral_code" => "NOPE00"})
    {:ok, friend} = signup(%{"referral_code" => String.downcase(code)})
    assert friend.referred_by_id == ctx.requester.id

    before = data(as(ctx.requester) |> get(~p"/api/me/referrals"))
    assert before["invited"] == 1 and before["successful"] == 0

    finish(friend, ctx.runner)
    finish(friend, ctx.runner)

    after_errand = data(as(ctx.requester) |> get(~p"/api/me/referrals"))
    assert after_errand["successful"] == 1
    assert after_errand["earned"] == Growth.reward()
    assert [%{"full_name" => "New", "rewarded" => true}] = after_errand["people"]

    mine = data(as(friend) |> get(~p"/api/me/referrals"))
    assert mine["referred_by"] == "Amina"
    assert mine["earned"] == Growth.reward()
    refute mine["can_redeem"]
  end

  test "a referral code can be added later by a new user", ctx do
    {:ok, %{code: code}} = Growth.referrals(ctx.requester)
    newcomer = register_user!(%{role: "runner"})

    redeemed = data(as(newcomer) |> post(~p"/api/me/referrals", %{"code" => code}))
    assert redeemed["referred_by"] == "Amina"

    again = as(newcomer) |> post(~p"/api/me/referrals", %{"code" => code})
    assert json_response(again, 409)["error"]["code"] == "REFERRAL_CLOSED"

    {:ok, %{code: theirs}} = Growth.referrals(newcomer)
    assert {:error, :invalid_referral} = Growth.redeem(ctx.requester, theirs)

    assert {:error, :invalid_referral} =
             Growth.redeem(ctx.runner, Growth.ensure_code(ctx.runner).referral_code)
  end

  test "business accounts get cheaper deliveries", ctx do
    user =
      data(
        as(ctx.requester)
        |> patch(~p"/api/me/business", %{
          "business_name" => "Amina's Shop",
          "business_kind" => "whatsapp",
          "business_address" => "Cairo Road",
          "business_location" => %{"lat" => -15.4167, "lng" => 28.2833}
        })
      )

    assert user["business"]["name"] == "Amina's Shop"
    assert user["business"]["location"]["lat"] == -15.4167

    attrs =
      task_attrs(%{
        "task_type" => "delivery",
        "pricing_mode" => "fixed",
        "order_reference" => "ORD-12"
      })
      |> Map.delete("estimated_cost")

    quoted = data(as(ctx.requester) |> post(~p"/api/pricing/quote", attrs))
    assert quoted["price"] == "55.00"
    assert quoted["discount"] == "15.00"

    task = data(as(ctx.requester) |> post(~p"/api/tasks", attrs), 201)
    assert task["estimated_cost"] == "55.00"
    assert task["order_reference"] == "ORD-12"
    assert task["requester"]["business_name"] == "Amina's Shop"

    summary = data(as(ctx.requester) |> get(~p"/api/me/business"))
    assert summary["errands"] == 1
    assert summary["saved"] == "15.00"

    cleared = data(as(ctx.requester) |> delete(~p"/api/me/business"))
    assert cleared["business"] == nil
  end

  test "signup can create a business or a community runner" do
    {:ok, shop} = signup(%{"business_name" => "Corner Shop", "business_kind" => "shop"})
    assert shop.business_name == "Corner Shop"

    {:ok, runner} =
      signup(%{"role" => "runner", "runner_kind" => "community", "runner_group" => "Kabulonga"})

    assert runner.runner_kind == :community
  end
end
