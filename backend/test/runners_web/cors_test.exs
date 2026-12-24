defmodule RunnersWeb.CORSTest do
  use RunnersWeb.ConnCase, async: false

  test "a browser preflight from another app is allowed", %{conn: conn} do
    conn =
      conn
      |> put_req_header("origin", "https://other-app.example")
      |> put_req_header("access-control-request-method", "POST")
      |> put_req_header("access-control-request-headers", "authorization,content-type")
      |> options(~p"/api/auth/login")

    assert conn.status == 204
    assert get_resp_header(conn, "access-control-allow-origin") == ["https://other-app.example"]

    assert get_resp_header(conn, "access-control-allow-headers") == [
             "authorization,content-type"
           ]
  end

  test "an API response includes the caller origin", %{conn: conn} do
    conn =
      conn
      |> put_req_header("origin", "https://other-app.example")
      |> get(~p"/api/health")

    assert json_response(conn, 200)["data"]["status"] == "ok"
    assert get_resp_header(conn, "access-control-allow-origin") == ["https://other-app.example"]
  end

  test "a listed origin is required when CORS_ORIGINS is set", %{conn: conn} do
    previous = Application.get_env(:runners, :cors_origins)
    Application.put_env(:runners, :cors_origins, ["https://allowed.example"])

    on_exit(fn -> Application.put_env(:runners, :cors_origins, previous) end)

    denied =
      conn
      |> put_req_header("origin", "https://other-app.example")
      |> get(~p"/api/health")

    assert get_resp_header(denied, "access-control-allow-origin") == []

    allowed =
      build_conn()
      |> put_req_header("origin", "https://allowed.example")
      |> get(~p"/api/health")

    assert get_resp_header(allowed, "access-control-allow-origin") == ["https://allowed.example"]
  end
end
