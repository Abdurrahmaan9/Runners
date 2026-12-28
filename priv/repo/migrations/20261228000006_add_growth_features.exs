defmodule Runners.Repo.Migrations.AddGrowthFeatures do
  use Ecto.Migration

  def up do
    alter table(:users) do
      add :referral_code, :string
      add :referred_by_id, references(:users, type: :uuid, on_delete: :nilify_all)
      add :referral_rewarded_at, :utc_datetime
      add :runner_kind, :string, null: false, default: "standard"
      add :runner_group, :string
      add :availability, {:array, :string}, null: false, default: []
      add :business_name, :string
      add :business_kind, :string
      add :business_address, :string
      add :business_landmark, :string
      add :business_lat, :float
      add :business_lng, :float
    end

    create unique_index(:users, [:referral_code])
    create index(:users, [:referred_by_id])

    create constraint(:users, :runner_kind_must_be_valid,
             check: "runner_kind IN ('standard', 'student', 'community')"
           )

    create constraint(:users, :business_kind_must_be_valid,
             check:
               "business_kind IS NULL OR business_kind IN ('shop', 'whatsapp', 'facebook', 'other')"
           )

    alter table(:tasks) do
      add :completed_at, :utc_datetime
      add :preferred_runner_kind, :string
      add :order_reference, :string
      add :business_discount, :decimal, precision: 12, scale: 2
    end

    create constraint(:tasks, :preferred_runner_kind_must_be_valid,
             check:
               "preferred_runner_kind IS NULL OR preferred_runner_kind IN ('student', 'community')"
           )

    execute "UPDATE tasks SET completed_at = updated_at WHERE status = 'completed'"
    create index(:tasks, [:runner_id, :completed_at], where: "status = 'completed'")
    create index(:tasks, [:inserted_at])
  end

  def down do
    drop index(:tasks, [:inserted_at])
    drop index(:tasks, [:runner_id, :completed_at])

    alter table(:tasks) do
      remove :completed_at
      remove :preferred_runner_kind
      remove :order_reference
      remove :business_discount
    end

    drop index(:users, [:referred_by_id])
    drop unique_index(:users, [:referral_code])

    alter table(:users) do
      remove :referral_code
      remove :referred_by_id
      remove :referral_rewarded_at
      remove :runner_kind
      remove :runner_group
      remove :availability
      remove :business_name
      remove :business_kind
      remove :business_address
      remove :business_landmark
      remove :business_lat
      remove :business_lng
    end
  end
end
