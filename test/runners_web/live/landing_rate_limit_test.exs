defmodule RunnersWeb.LandingRateLimitTest do
  use RunnersWeb.ConnCase, async: true

  alias Runners.Waitlist
  alias Runners.Waitlist.RateLimit

  test "a join is refused after the connection reaches the limit", %{conn: conn} do
    limit =
      :runners
      |> Application.fetch_env!(:waitlist_rate_limit)
      |> Keyword.fetch!(:limit)

    ip = "198.51.100.40"

    Enum.each(1..limit, fn _ ->
      assert RateLimit.check(ip) == :ok
    end)

    {:ok, view, _html} =
      conn
      |> put_req_header("x-forwarded-for", ip)
      |> live(~p"/")

    html =
      view
      |> form("#waitlist-form",
        entry: %{contact: "0971 000 506", role: "requester"}
      )
      |> render_submit()

    assert html =~ "Too many attempts from this connection"
    assert html =~ "waitlist-form"
    assert Waitlist.count() == 0
  end
end
