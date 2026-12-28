defmodule Runners.Safety.Verification do
  @moduledoc """
  A runner's NRC and selfie submitted for admin review. Identity fields are
  encrypted with `Runners.Safety.Vault`.
  """

  use Ecto.Schema

  alias Runners.Accounts.User

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "runner_verifications" do
    field :status, Ecto.Enum, values: [:pending, :approved, :rejected], default: :pending
    field :nrc_number, :binary, redact: true
    field :nrc_front, :binary, redact: true
    field :nrc_back, :binary, redact: true
    field :selfie, :binary, redact: true
    field :vehicle, :string
    field :rejection_reason, :string
    field :reviewed_at, :utc_datetime

    belongs_to :user, User
    belongs_to :reviewed_by, User

    timestamps(type: :utc_datetime)
  end
end
