defmodule RunnersWeb.GrowthController do
  use RunnersWeb, :controller

  alias Runners.Auth.Guardian
  alias Runners.Geospatial.Point
  alias Runners.Growth
  alias RunnersWeb.UserJSON

  action_fallback RunnersWeb.FallbackController

  def earnings(conn, _params) do
    with {:ok, data} <- Growth.earnings(user(conn)), do: ok(conn, data)
  end

  def busy_areas(conn, params) do
    user = user(conn)

    with {:ok, near} <- near(params, user),
         {:ok, data} <- Growth.busy_areas(user, near) do
      ok(conn, data)
    end
  end

  def community(conn, params) do
    with {:ok, user} <- Growth.set_community(user(conn), params) do
      json(conn, %{data: UserJSON.data(user)})
    end
  end

  def business(conn, _params) do
    with {:ok, data} <- Growth.business_summary(user(conn)), do: ok(conn, data)
  end

  def set_business(conn, params) do
    with {:ok, user} <- Growth.set_business(user(conn), params) do
      json(conn, %{data: UserJSON.data(user)})
    end
  end

  def clear_business(conn, _params) do
    with {:ok, user} <- Growth.clear_business(user(conn)) do
      json(conn, %{data: UserJSON.data(user)})
    end
  end

  def referrals(conn, _params) do
    with {:ok, data} <- Growth.referrals(user(conn)), do: ok(conn, data)
  end

  def redeem(conn, params) do
    with {:ok, data} <- Growth.redeem(user(conn), params["code"]), do: ok(conn, data)
  end

  defp near(%{"lat" => lat, "lng" => lng}, _user), do: Point.parse(%{"lat" => lat, "lng" => lng})

  defp near(_params, %{runner_profile: %{current_lat: lat, current_lng: lng}}),
    do: {:ok, Point.from_coords(lat, lng)}

  defp near(_params, _user), do: {:ok, nil}

  defp ok(conn, data), do: json(conn, %{data: encode(data)})

  defp encode(%Decimal{} = value), do: value |> Decimal.round(2) |> Decimal.to_string(:normal)
  defp encode(%Date{} = value), do: value
  defp encode(%DateTime{} = value), do: value
  defp encode(value) when is_map(value), do: Map.new(value, fn {k, v} -> {k, encode(v)} end)
  defp encode(value) when is_list(value), do: Enum.map(value, &encode/1)
  defp encode(value), do: value

  defp user(conn), do: Guardian.Plug.current_resource(conn)
end
