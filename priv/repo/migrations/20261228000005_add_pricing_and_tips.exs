defmodule Runners.Repo.Migrations.AddPricingAndTips do
  use Ecto.Migration

  def change do
    alter table(:tasks) do
      add :pricing_mode, :string
      add :fixed_price, :decimal, precision: 12, scale: 2
      add :distance_km, :float
      add :tip_amount, :decimal, precision: 12, scale: 2
      add :tipped_at, :utc_datetime
    end

    create constraint(:tasks, :pricing_mode_must_be_valid,
             check: "pricing_mode IS NULL OR pricing_mode IN ('fixed', 'offer')"
           )

    create constraint(:tasks, :tip_amount_must_be_positive,
             check: "tip_amount IS NULL OR tip_amount > 0"
           )

    create table(:price_offers, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :task_id, references(:tasks, type: :uuid, on_delete: :delete_all), null: false
      add :runner_id, references(:users, type: :uuid, on_delete: :delete_all), null: false
      add :amount, :decimal, precision: 12, scale: 2, null: false
      add :status, :string, null: false, default: "pending"
      add :expires_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:price_offers, [:task_id, :runner_id])
    create index(:price_offers, [:runner_id])

    create constraint(:price_offers, :price_offer_status_must_be_valid,
             check: "status IN ('pending', 'accepted', 'declined', 'withdrawn', 'closed')"
           )
  end
end
