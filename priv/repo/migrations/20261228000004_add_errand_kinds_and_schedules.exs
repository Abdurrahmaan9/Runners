defmodule Runners.Repo.Migrations.AddErrandKindsAndSchedules do
  use Ecto.Migration

  def up do
    drop constraint(:tasks, :task_type_must_be_valid)

    create constraint(:tasks, :task_type_must_be_valid,
             check:
               "task_type IN ('store_pickup', 'delivery', 'home_chore', 'queue_sitting', 'top_up')"
           )

    create table(:errand_schedules, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :requester_id, references(:users, type: :uuid, on_delete: :delete_all), null: false
      add :frequency, :string, null: false
      add :starts_at, :utc_datetime, null: false
      add :next_at, :utc_datetime, null: false
      add :active, :boolean, null: false, default: true
      add :template, :map, null: false
      add :dropoff_photo, :binary
      add :voice_note, :binary
      add :voice_note_seconds, :integer

      timestamps(type: :utc_datetime)
    end

    create index(:errand_schedules, [:requester_id])
    create index(:errand_schedules, [:next_at], where: "active")

    create constraint(:errand_schedules, :schedule_frequency_must_be_valid,
             check: "frequency IN ('daily', 'weekly', 'biweekly', 'monthly')"
           )

    alter table(:tasks) do
      add :budget_cap, :decimal, precision: 12, scale: 2
      add :amount_spent, :decimal, precision: 12, scale: 2
      add :queue_place, :string
      add :max_wait_minutes, :integer
      add :queue_ahead, :integer
      add :queue_updated_at, :utc_datetime
      add :topup_kind, :string
      add :topup_provider, :string
      add :topup_account, :string
      add :topup_amount, :decimal, precision: 12, scale: 2
      add :topup_reference, :string
      add :item_kind, :string
      add :return_signed, :boolean, null: false, default: false
      add :scheduled_for, :utc_datetime
      add :dispatched_at, :utc_datetime
      add :schedule_id, references(:errand_schedules, type: :uuid, on_delete: :nilify_all)
    end

    create index(:tasks, [:scheduled_for], where: "scheduled_for IS NOT NULL")
    create unique_index(:tasks, [:schedule_id, :scheduled_for], where: "schedule_id IS NOT NULL")
  end

  def down do
    alter table(:tasks) do
      remove :budget_cap
      remove :amount_spent
      remove :queue_place
      remove :max_wait_minutes
      remove :queue_ahead
      remove :queue_updated_at
      remove :topup_kind
      remove :topup_provider
      remove :topup_account
      remove :topup_amount
      remove :topup_reference
      remove :item_kind
      remove :return_signed
      remove :scheduled_for
      remove :dispatched_at
      remove :schedule_id
    end

    drop table(:errand_schedules)
    execute "DELETE FROM tasks WHERE task_type IN ('queue_sitting', 'top_up')"
    drop constraint(:tasks, :task_type_must_be_valid)

    create constraint(:tasks, :task_type_must_be_valid,
             check: "task_type IN ('store_pickup', 'delivery', 'home_chore')"
           )
  end
end
