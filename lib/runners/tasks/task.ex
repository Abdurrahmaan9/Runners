defmodule Runners.Tasks.Task do
  @moduledoc """
  An errand posted by a requester and optionally claimed by a runner.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias Runners.Accounts.User

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @task_types [:store_pickup, :delivery, :home_chore]
  @max_cost Decimal.new("10000000")

  schema "tasks" do
    field :title, :string
    field :description, :string
    field :task_type, Ecto.Enum, values: @task_types
    field :status, Ecto.Enum, values: Runners.Tasks.Status.statuses(), default: :posted
    field :pickup_address, :string
    field :pickup_lat, :float
    field :pickup_lng, :float
    field :dropoff_address, :string
    field :dropoff_lat, :float
    field :dropoff_lng, :float
    field :estimated_cost, :decimal
    field :pickup_landmark, :string
    field :dropoff_landmark, :string
    field :dropoff_photo_version, :binary_id
    field :voice_note_version, :binary_id
    field :voice_note_seconds, :integer
    field :handover_pin, :string, redact: true
    field :handover_attempts, :integer, default: 0
    field :proof_pickup_version, :binary_id
    field :proof_receipt_version, :binary_id
    field :proof_dropoff_version, :binary_id
    field :share_token, :string, redact: true
    field :share_expires_at, :utc_datetime

    belongs_to :requester, User
    belongs_to :runner, User

    timestamps(type: :utc_datetime)
  end

  def task_types, do: @task_types

  def changeset(task, attrs, media_changes \\ []) do
    task
    |> cast(attrs, [
      :title,
      :description,
      :task_type,
      :pickup_address,
      :pickup_lat,
      :pickup_lng,
      :dropoff_address,
      :dropoff_lat,
      :dropoff_lng,
      :estimated_cost,
      :pickup_landmark,
      :dropoff_landmark
    ])
    |> put_media(media_changes)
    |> validate_description()
    |> validate_required([
      :title,
      :task_type,
      :pickup_address,
      :dropoff_address,
      :dropoff_lat,
      :dropoff_lng,
      :estimated_cost
    ])
    |> update_change(:title, &trim/1)
    |> update_change(:description, &trim/1)
    |> update_change(:pickup_address, &trim/1)
    |> update_change(:dropoff_address, &trim/1)
    |> update_change(:pickup_landmark, &trim/1)
    |> update_change(:dropoff_landmark, &trim/1)
    |> validate_length(:title, min: 3, max: 140)
    |> validate_length(:description, max: 5_000)
    |> validate_length(:pickup_address, min: 3, max: 300)
    |> validate_length(:dropoff_address, min: 3, max: 300)
    |> validate_length(:pickup_landmark, max: 200)
    |> validate_length(:dropoff_landmark, max: 200)
    |> validate_number(:estimated_cost,
      greater_than_or_equal_to: 0,
      less_than_or_equal_to: @max_cost
    )
    |> foreign_key_constraint(:requester_id)
    |> foreign_key_constraint(:runner_id)
  end

  defp put_media(changeset, changes) do
    Enum.reduce(changes, changeset, fn
      {:dropoff_photo, nil}, acc ->
        put_change(acc, :dropoff_photo_version, nil)

      {:dropoff_photo, media}, acc ->
        put_change(acc, :dropoff_photo_version, media.id)

      {:voice_note, nil}, acc ->
        acc
        |> put_change(:voice_note_version, nil)
        |> put_change(:voice_note_seconds, nil)

      {:voice_note, media}, acc ->
        acc
        |> put_change(:voice_note_version, media.id)
        |> put_change(:voice_note_seconds, media.duration_seconds)
    end)
  end

  # A recorded voice note can stand in for typed instructions.
  defp validate_description(changeset) do
    if is_nil(get_field(changeset, :voice_note_version)) do
      validate_required(changeset, [:description])
    else
      case get_field(changeset, :description) do
        nil -> put_change(changeset, :description, "")
        _description -> changeset
      end
    end
  end

  defp trim(nil), do: nil
  defp trim(value) when is_binary(value), do: String.trim(value)
end
