defmodule Runners.Waitlist.RateLimitTest do
  use ExUnit.Case, async: true

  alias Runners.Waitlist.RateLimit

  test "allows attempts up to the limit and then rejects the same IP" do
    limit =
      :runners
      |> Application.fetch_env!(:waitlist_rate_limit)
      |> Keyword.fetch!(:limit)

    ip = "203.0.113.10"
    other_ip = "203.0.113.11"

    Enum.each(1..limit, fn _ ->
      assert RateLimit.check(ip) == :ok
    end)

    assert RateLimit.check(ip) == :error
    assert RateLimit.check(other_ip) == :ok
  end
end
