defmodule RunnersWeb.CORS do
  @moduledoc """
  Lets another web app call this API from the browser.

  `CORS_ORIGINS` is `*` or a comma-separated list of origins. A request with
  no `Origin` header, such as the mobile app, is left unchanged.
  """

  import Plug.Conn

  @behaviour Plug

  @methods "GET, POST, PUT, PATCH, DELETE, OPTIONS"
  @headers "authorization, content-type, accept, x-requested-with"

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    conn = register_before_send(conn, &put_cors_headers/1)

    if conn.method == "OPTIONS" do
      conn
      |> put_cors_headers()
      |> send_resp(204, "")
      |> halt()
    else
      conn
    end
  end

  def origins do
    Application.get_env(:runners, :cors_origins, :any)
  end

  def parse(nil), do: :any
  def parse(""), do: :any
  def parse("*"), do: :any

  def parse(value) when is_binary(value) do
    value
    |> String.split(",")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  def check_origin(:any), do: false
  def check_origin(origins) when is_list(origins), do: origins

  defp put_cors_headers(conn) do
    case allowed_origin(conn) do
      nil ->
        conn

      origin ->
        conn
        |> put_resp_header("access-control-allow-origin", origin)
        |> put_resp_header("access-control-allow-methods", @methods)
        |> put_resp_header("access-control-allow-headers", request_headers(conn))
        |> put_resp_header("access-control-max-age", "86400")
        |> put_resp_header("vary", "Origin")
    end
  end

  defp allowed_origin(conn) do
    case {get_req_header(conn, "origin"), origins()} do
      {[], _} -> nil
      {[origin | _], :any} -> origin
      {[origin | _], allowed} when is_list(allowed) -> if origin in allowed, do: origin
      _ -> nil
    end
  end

  defp request_headers(conn) do
    case get_req_header(conn, "access-control-request-headers") do
      [headers | _] when headers != "" -> headers
      _ -> @headers
    end
  end
end
