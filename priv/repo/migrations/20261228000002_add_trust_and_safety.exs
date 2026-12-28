defmodule Runners.Repo.Migrations.AddTrustAndSafety do
  use Ecto.Migration

  def up do
    alter table(:tasks) do
      add :handover_pin, :string
      add :handover_attempts, :integer, null: false, default: 0
      add :proof_pickup_version, :uuid
      add :proof_receipt_version, :uuid
      add :proof_dropoff_version, :uuid
      add :share_token, :string
      add :share_expires_at, :utc_datetime
    end

    create unique_index(:tasks, [:share_token])

    drop constraint(:task_media, :task_media_kind_must_be_valid)

    create constraint(:task_media, :task_media_kind_must_be_valid,
             check:
               "kind IN ('dropoff_photo', 'voice_note', 'proof_pickup', 'proof_receipt', 'proof_dropoff')"
           )

    create table(:runner_verifications, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :user_id, references(:users, type: :uuid, on_delete: :delete_all), null: false
      add :status, :string, null: false, default: "pending"
      add :nrc_number, :binary, null: false
      add :nrc_front, :binary, null: false
      add :nrc_back, :binary, null: false
      add :selfie, :binary, null: false
      add :vehicle, :string
      add :rejection_reason, :string
      add :reviewed_by_id, references(:users, type: :uuid, on_delete: :nilify_all)
      add :reviewed_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:runner_verifications, [:user_id])
    create index(:runner_verifications, [:status])

    create constraint(:runner_verifications, :runner_verification_status_must_be_valid,
             check: "status IN ('pending', 'approved', 'rejected')"
           )

    create table(:sos_alerts, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :runner_id, references(:users, type: :uuid, on_delete: :restrict), null: false
      add :task_id, references(:tasks, type: :uuid, on_delete: :nilify_all)
      add :lat, :float
      add :lng, :float
      add :status, :string, null: false, default: "open"
      add :resolved_by_id, references(:users, type: :uuid, on_delete: :nilify_all)
      add :resolved_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create index(:sos_alerts, [:status, :inserted_at])

    create constraint(:sos_alerts, :sos_alert_status_must_be_valid,
             check: "status IN ('open', 'resolved')"
           )

    execute """
    UPDATE runner_profiles SET is_online = false
    WHERE user_id IN (SELECT id FROM users WHERE is_verified = false)
    """
  end

  def down do
    drop table(:sos_alerts)
    drop table(:runner_verifications)

    execute "DELETE FROM task_media WHERE kind LIKE 'proof_%'"
    drop constraint(:task_media, :task_media_kind_must_be_valid)

    create constraint(:task_media, :task_media_kind_must_be_valid,
             check: "kind IN ('dropoff_photo', 'voice_note')"
           )

    drop index(:tasks, [:share_token])

    alter table(:tasks) do
      remove :handover_pin
      remove :handover_attempts
      remove :proof_pickup_version
      remove :proof_receipt_version
      remove :proof_dropoff_version
      remove :share_token
      remove :share_expires_at
    end
  end
end
