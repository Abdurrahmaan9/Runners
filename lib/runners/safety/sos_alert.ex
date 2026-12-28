defmodule Runners.Safety.SosAlert do
  @moduledoc "An emergency alert raised by a runner."

  use Ecto.Schema

  alias Runners.Accounts.User

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "sos_alerts" do
    field :lat, :float
    field :lng, :float
    field :status, Ecto.Enum, values: [:open, :resolved], default: :open
    field :resolved_at, :utc_datetime

    belongs_to :runner, User
    belongs_to :task, Runners.Tasks.Task
    belongs_to :resolved_by, User

    timestamps(type: :utc_datetime)
  end
end
