defmodule RunnersWeb.Plugs.WaitlistRateLimit do
  @moduledoc """
  Rejects waitlist form posts from an IP that has joined too often.
  """

  import Plug.Conn

  alias Runners.Waitlist.RateLimit

  def init(opts), do: opts

  def call(%Plug.Conn{method: "POST", request_path: "/"} = conn, _opts) do
    case RateLimit.check(client_ip(conn)) do
      :ok ->
        conn

      :error ->
        conn
        |> put_resp_content_type("text/plain")
        |> send_resp(429, "Too many waitlist attempts. Try again later.")
        |> halt()
    end
  end

  def call(conn, _opts), do: conn

  def client_ip(conn) do
    case get_req_header(conn, "x-forwarded-for") do
      [forwarded | _] ->
        forwarded
        |> String.split(",")
        |> List.first()
        |> String.trim()

      [] ->
        conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end
end
