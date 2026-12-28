defmodule Runners.Recipients.Update do
  @moduledoc "One status update sent to an errand's recipient."

  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "recipient_updates" do
    field :task_status, Ecto.Enum, values: Runners.Tasks.Status.statuses()
    field :channel, Ecto.Enum, values: [:sms, :whatsapp]
    field :state, Ecto.Enum, values: [:queued, :sent, :failed, :manual], default: :queued
    field :attempts, :integer, default: 0
    field :error, :string

    belongs_to :task, Runners.Tasks.Task

    timestamps(type: :utc_datetime)
  end
end
