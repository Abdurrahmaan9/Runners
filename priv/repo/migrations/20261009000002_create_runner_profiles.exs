defmodule Runners.Repo.Migrations.CreateRunnerProfiles do
  use Ecto.Migration

  def change do
    create table(:runner_profiles, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :user_id, references(:users, type: :uuid, on_delete: :delete_all), null: false
      add :is_online, :boolean, null: false, default: false
      add :current_lat, :float
      add :current_lng, :float
      add :last_location_update, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:runner_profiles, [:user_id])
    create index(:runner_profiles, [:is_online])
    create index(:runner_profiles, [:current_lat, :current_lng])
  end
end
