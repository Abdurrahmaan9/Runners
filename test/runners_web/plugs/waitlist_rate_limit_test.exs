defmodule RunnersWeb.Plugs.WaitlistRateLimitTest do
  use ExUnit.Case, async: true

  import Plug.Test
  import Plug.Conn

  alias Runners.Waitlist.RateLimit
  alias RunnersWeb.Plugs.WaitlistRateLimit

  test "page views are not rate limited" do
    conn =
      conn(:get, "/")
      |> put_req_header("x-forwarded-for", "198.51.100.50")
      |> WaitlistRateLimit.call([])

    refute conn.halted
    assert conn.status == nil
  end

  test "a waitlist post is rejected after the IP reaches the limit" do
    limit =
      :runners
      |> Application.fetch_env!(:waitlist_rate_limit)
      |> Keyword.fetch!(:limit)

    ip = "198.51.100.51"

    Enum.each(1..limit, fn _ ->
      assert RateLimit.check(ip) == :ok
    end)

    conn =
      conn(:post, "/")
      |> put_req_header("x-forwarded-for", ip)
      |> WaitlistRateLimit.call([])

    assert conn.halted
    assert conn.status == 429
    assert conn.resp_body =~ "Too many waitlist attempts"
  end

  test "the forwarded client IP is used when present" do
    conn =
      conn(:post, "/")
      |> put_req_header("x-forwarded-for", "198.51.100.20, 10.0.0.1")
      |> WaitlistRateLimit.call([])

    refute conn.halted

    other =
      conn(:post, "/")
      |> put_req_header("x-forwarded-for", "198.51.100.21")
      |> WaitlistRateLimit.call([])

    refute other.halted
  end
end
