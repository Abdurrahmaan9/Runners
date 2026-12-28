defmodule Runners.Repo.Migrations.AddRecipientsAndLocationTrail do
  use Ecto.Migration

  def change do
    alter table(:tasks) do
      add :recipient_name, :string
      add :recipient_phone, :string
      add :recipient_channel, :string
      add :recipient_token, :string
    end

    create unique_index(:tasks, [:recipient_token])

    create constraint(:tasks, :task_recipient_channel_must_be_valid,
             check: "recipient_channel IS NULL OR recipient_channel IN ('sms', 'whatsapp')"
           )

    create table(:recipient_updates, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :task_id, references(:tasks, type: :uuid, on_delete: :delete_all), null: false
      add :task_status, :string, null: false
      add :channel, :string, null: false
      add :state, :string, null: false, default: "queued"
      add :attempts, :integer, null: false, default: 0
      add :error, :string

      timestamps(type: :utc_datetime)
    end

    create unique_index(:recipient_updates, [:task_id, :task_status])

    create table(:location_pings, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :task_id, references(:tasks, type: :uuid, on_delete: :delete_all), null: false
      add :runner_id, references(:users, type: :uuid, on_delete: :delete_all), null: false
      add :lat, :float, null: false
      add :lng, :float, null: false
      add :recorded_at, :utc_datetime, null: false
    end

    create unique_index(:location_pings, [:task_id, :recorded_at])
  end
end
