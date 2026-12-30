defmodule RunnersWeb.LandingLiveTest do
  use RunnersWeb.ConnCase, async: true

  alias Runners.Waitlist

  test "the root path serves the landing hero and waitlist form", %{conn: conn} do
    conn = get(conn, ~p"/")
    html = html_response(conn, 200)

    assert html =~ "Errands, run."
    assert html =~ "Need it done? Get a"
    assert html =~ "Runner."
    assert html =~ "I need errands done"
    assert html =~ "I want to run"
    assert html =~ "Join the waitlist"
    assert html =~ "Launching first in Lusaka"
    assert html =~ "runner-lockup-for-dark-bg.svg"
    assert html =~ "/assets/css/app.css"
    assert html =~ "hero-media"
    assert html =~ "How it works"
    assert html =~ "Bring every errand to your"
    assert html =~ "DOORSTEP" or html =~ "doorstep"
    assert html =~ "What runners do"
    assert html =~ "Built on trust"
    assert html =~ "Join as a runner"
    assert html =~ "Payments are not part of the first release"
    assert html =~ "© 2026 Runner · Lusaka, Zambia"
    assert html =~ "requester-home.webp"
    assert html =~ "live-tracking.webp"
    assert html =~ "runner-alert.webp"
    assert html =~ "phx-hook=\"Reveal\""
    assert html =~ "phone-runner-move"
    assert html =~ "phone-float"
    assert html =~ "name=\"description\""
    assert html =~ "property=\"og:title\""
    assert html =~ "name=\"twitter:card\""
    assert html =~ "name=\"entry[company]\""
  end

  test "join as a runner preselects the runner role", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    html = view |> element("a", "Join as a runner") |> render_click()

    assert html =~ ~s(value="runner")
    assert has_element?(view, "input[name='entry[role]'][value='runner'][checked]")
  end

  test "the health check stays a JSON API response", %{conn: conn} do
    conn = get(conn, ~p"/api/health")

    assert json_response(conn, 200) == %{"data" => %{"status" => "ok"}}
  end

  test "live validation shows an inline error for a bad contact", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    html =
      view
      |> form("#waitlist-form", entry: %{contact: "123", role: "requester"})
      |> render_change()

    assert html =~ "must be a Zambian number"
    assert Waitlist.count() == 0
  end

  test "joining with a phone number shows the thank-you state", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    html =
      view
      |> form("#waitlist-form",
        entry: %{contact: "0971 234 567", role: "requester"}
      )
      |> render_submit()

    assert html =~ "id=\"waitlist\""
    assert html =~ "on the list."
    refute html =~ "waitlist-form"

    assert [%{contact: "+260971234567", role: :requester, source: "hero"}] =
             Waitlist.list_entries()
  end

  test "joining as a runner stores the runner role", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    view
    |> form("#waitlist-form",
      entry: %{contact: "runner@example.com", role: "runner"}
    )
    |> render_submit()

    assert [%{contact: "runner@example.com", role: :runner}] =
             Waitlist.list_entries()
  end

  test "a duplicate contact stays on the form with an inline error", %{
    conn: conn
  } do
    assert {:ok, _entry} =
             Waitlist.join(%{"contact" => "971234567", "role" => "requester"})

    {:ok, view, _html} = live(conn, ~p"/")

    html =
      view
      |> form("#waitlist-form",
        entry: %{contact: "0971234567", role: "runner"}
      )
      |> render_submit()

    assert html =~ "is already on the waitlist"
    assert html =~ "waitlist-form"
    assert Waitlist.count() == 1
  end

  test "a filled honeypot pretends to join without saving", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    html =
      view
      |> form("#waitlist-form",
        entry: %{
          contact: "0971 555 010",
          role: "requester",
          company: "Spam Co"
        }
      )
      |> render_submit()

    assert html =~ "on the list."
    assert Waitlist.count() == 0
  end
end
