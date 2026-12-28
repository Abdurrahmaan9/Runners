defmodule Runners.Geospatial.LocationPing do
  @moduledoc "A GPS point recorded while a runner was offline on an errand."

  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "location_pings" do
    field :lat, :float
    field :lng, :float
    field :recorded_at, :utc_datetime

    belongs_to :task, Runners.Tasks.Task
    belongs_to :runner, Runners.Accounts.User
  end
end
