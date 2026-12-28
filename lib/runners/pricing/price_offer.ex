defmodule Runners.Pricing.PriceOffer do
  @moduledoc "A runner's counter offer on an errand priced by the requester."

  use Ecto.Schema

  alias Runners.Accounts.User
  alias Runners.Tasks.Task

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "price_offers" do
    field :amount, :decimal

    field :status, Ecto.Enum,
      values: [:pending, :accepted, :declined, :withdrawn, :closed],
      default: :pending

    field :expires_at, :utc_datetime

    belongs_to :task, Task
    belongs_to :runner, User

    timestamps(type: :utc_datetime)
  end
end
