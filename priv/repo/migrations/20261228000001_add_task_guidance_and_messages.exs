defmodule Runners.Repo.Migrations.AddTaskGuidanceAndMessages do
  use Ecto.Migration

  def change do
    alter table(:tasks) do
      add :pickup_landmark, :string
      add :dropoff_landmark, :string
      add :dropoff_photo_version, :uuid
      add :voice_note_version, :uuid
      add :voice_note_seconds, :integer
    end

    create table(:task_media, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :task_id, references(:tasks, type: :uuid, on_delete: :delete_all), null: false
      add :kind, :string, null: false
      add :content_type, :string, null: false
      add :data, :binary, null: false
      add :duration_seconds, :integer

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:task_media, [:task_id, :kind])

    create constraint(:task_media, :task_media_kind_must_be_valid,
             check: "kind IN ('dropoff_photo', 'voice_note')"
           )

    create table(:task_messages, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :task_id, references(:tasks, type: :uuid, on_delete: :delete_all), null: false
      add :sender_id, references(:users, type: :uuid, on_delete: :restrict), null: false
      add :body, :text, null: false

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:task_messages, [:task_id, :inserted_at])
  end
end
