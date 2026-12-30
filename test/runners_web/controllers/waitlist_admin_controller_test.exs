defmodule RunnersWeb.WaitlistAdminControllerTest do
  use RunnersWeb.ConnCase, async: true

  alias Runners.Waitlist

  @auth Plug.BasicAuth.encode_basic_auth("waitlist", "waitlist-dev")

  test "the waitlist admin page requires basic auth", %{conn: conn} do
    conn = get(conn, ~p"/admin/waitlist")
    assert response(conn, 401)
  end

  test "an authenticated admin can see entries and export CSV", %{conn: conn} do
    {:ok, _entry} =
      Waitlist.join(%{
        "contact" => "971000404",
        "role" => "requester",
        "source" => "hero"
      })

    conn =
      conn
      |> put_req_header("authorization", @auth)
      |> get(~p"/admin/waitlist")

    html = html_response(conn, 200)
    assert html =~ "Waitlist"
    assert html =~ "+260971000404"
    assert html =~ "Export CSV"
    assert html =~ "noindex"

    conn =
      build_conn()
      |> put_req_header("authorization", @auth)
      |> get(~p"/admin/waitlist.csv")

    assert response(conn, 200) =~ "+260971000404,phone,requester,hero,"
    assert get_resp_header(conn, "content-type") |> hd() =~ "text/csv"
  end
end
