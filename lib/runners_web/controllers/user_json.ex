defmodule RunnersWeb.UserJSON do
  @moduledoc false

  alias Runners.Accounts.RunnerProfile
  alias Runners.Accounts.User
  alias Runners.Geospatial.Point

  def index(%{users: users}) do
    %{data: Enum.map(users, &data/1)}
  end

  def show(%{user: user}) do
    %{data: data(user)}
  end

  def data(%User{} = user) do
    %{
      id: user.id,
      phone_number: user.phone_number,
      full_name: user.full_name,
      role: user.role,
      is_verified: user.is_verified,
      blocked: user.blocked,
      inserted_at: user.inserted_at,
      runner_kind: user.runner_kind,
      runner_group: user.runner_group,
      availability: user.availability || [],
      business: business(user),
      runner_profile: profile(user.runner_profile)
    }
  end

  defp business(%User{business_name: nil}), do: nil

  defp business(user) do
    %{
      name: user.business_name,
      kind: user.business_kind,
      address: user.business_address,
      landmark: user.business_landmark,
      location: Point.from_coords(user.business_lat, user.business_lng)
    }
  end

  def profile(%RunnerProfile{} = profile) do
    %{
      id: profile.id,
      is_online: profile.is_online,
      current_location: Point.from_coords(profile.current_lat, profile.current_lng),
      last_location_update: profile.last_location_update
    }
  end

  def profile(%Ecto.Association.NotLoaded{}), do: nil
  def profile(nil), do: nil
end
