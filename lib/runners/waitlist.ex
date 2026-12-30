defmodule Runners.Waitlist do
  @moduledoc """
  Waitlist signups for the public launch page.
  """

  import Ecto.Query, warn: false

  alias Runners.Repo
  alias Runners.Waitlist.Entry

  @doc """
  Adds a requester or runner to the waitlist.

  Phone numbers are stored as +260… and emails are stored in lowercase.
  A contact that is already on the list returns a changeset error.
  """
  def join(attrs) when is_map(attrs) do
    %Entry{}
    |> Entry.changeset(attrs)
    |> Repo.insert(log: false)
  end

  @doc """
  Returns a changeset for live form validation. Does not insert a row.
  """
  def change_entry(%Entry{} = entry \\ %Entry{}, attrs \\ %{}) do
    entry
    |> Entry.changeset(attrs)
    |> reject_existing_contact()
  end

  defp reject_existing_contact(%Ecto.Changeset{valid?: true} = changeset) do
    contact = Ecto.Changeset.get_field(changeset, :contact)

    if contact && Repo.get_by(Entry, [contact: contact], log: false) do
      Ecto.Changeset.add_error(changeset, :contact, "is already on the waitlist")
    else
      changeset
    end
  end

  defp reject_existing_contact(changeset), do: changeset

  @doc """
  Number of waitlist entries.
  """
  def count do
    Repo.aggregate(Entry, :count, :id, log: false)
  end

  @doc """
  Lists waitlist entries for admin use, newest first.

  Options: `:role`, `:contact_type`, and `:limit`.
  """
  def list_entries(opts \\ []) do
    Entry
    |> maybe_filter(:role, opts[:role])
    |> maybe_filter(:contact_type, opts[:contact_type])
    |> order_by([entry], desc: entry.inserted_at, desc: entry.id)
    |> maybe_limit(opts[:limit])
    |> Repo.all(log: false)
  end

  defp maybe_filter(query, _field, nil), do: query

  defp maybe_filter(query, field, value) do
    where(query, [entry], field(entry, ^field) == ^value)
  end

  defp maybe_limit(query, limit) when is_integer(limit) and limit > 0 do
    limit(query, ^limit)
  end

  defp maybe_limit(query, _limit), do: query

  @doc """
  Builds a CSV export of every waitlist entry, newest first.
  """
  def to_csv do
    header = "contact,contact_type,role,source,inserted_at\n"

    rows =
      Enum.map(list_entries(), fn entry ->
        [
          entry.contact,
          entry.contact_type,
          entry.role,
          entry.source || "",
          DateTime.to_iso8601(entry.inserted_at)
        ]
        |> Enum.map(&csv_escape/1)
        |> Enum.join(",")
      end)

    header <> Enum.join(rows, "\n") <> if(rows == [], do: "", else: "\n")
  end

  defp csv_escape(value) do
    value = to_string(value)

    if String.contains?(value, [",", "\"", "\n"]) do
      "\"" <> String.replace(value, "\"", "\"\"") <> "\""
    else
      value
    end
  end
end
