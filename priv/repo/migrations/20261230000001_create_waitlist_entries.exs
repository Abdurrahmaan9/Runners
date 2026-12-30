defmodule Runners.Repo.Migrations.CreateWaitlistEntries do
  use Ecto.Migration

  def change do
    create table(:waitlist_entries, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :contact, :string, null: false
      add :contact_type, :string, null: false
      add :role, :string, null: false
      add :source, :string

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:waitlist_entries, [:contact])

    create constraint(:waitlist_entries, :contact_type_must_be_valid,
             check: "contact_type IN ('phone', 'email')"
           )

    create constraint(:waitlist_entries, :role_must_be_valid,
             check: "role IN ('requester', 'runner')"
           )
  end
end
