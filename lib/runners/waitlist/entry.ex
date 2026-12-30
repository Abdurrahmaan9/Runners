defmodule Runners.Waitlist.Entry do
  @moduledoc """
  A waitlist signup. Phone numbers are stored as +260… and emails are
  stored in lowercase.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias Runners.Accounts.User

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @contact_types [:phone, :email]
  @roles [:requester, :runner]
  @phone_format ~r/^\+260\d{9}$/
  @email_format ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/

  schema "waitlist_entries" do
    field :contact, :string
    field :contact_type, Ecto.Enum, values: @contact_types
    field :role, Ecto.Enum, values: @roles
    field :source, :string

    timestamps(type: :utc_datetime_usec)
  end

  def contact_types, do: @contact_types
  def roles, do: @roles

  def changeset(entry, attrs) do
    entry
    |> cast(attrs, [:contact, :contact_type, :role, :source])
    |> update_change(:contact, &trim/1)
    |> update_change(:source, &blank_to_nil/1)
    |> put_contact_type()
    |> normalize_contact()
    |> validate_required([:contact, :contact_type, :role])
    |> validate_inclusion(:contact_type, @contact_types)
    |> validate_inclusion(:role, @roles, message: "must be requester or runner")
    |> validate_contact()
    |> validate_length(:source, max: 80)
    |> unique_constraint(:contact, message: "is already on the waitlist")
  end

  defp put_contact_type(changeset) do
    case {get_field(changeset, :contact_type), get_field(changeset, :contact)} do
      {nil, contact} when is_binary(contact) ->
        put_change(changeset, :contact_type, infer_contact_type(contact))

      _other ->
        changeset
    end
  end

  defp infer_contact_type(contact) do
    if String.contains?(contact, "@"), do: :email, else: :phone
  end

  defp normalize_contact(changeset) do
    case {get_field(changeset, :contact_type), get_change(changeset, :contact)} do
      {:phone, contact} when is_binary(contact) ->
        put_change(changeset, :contact, User.normalize_phone(contact))

      {:email, contact} when is_binary(contact) ->
        put_change(changeset, :contact, String.downcase(contact))

      _other ->
        changeset
    end
  end

  defp validate_contact(changeset) do
    case get_field(changeset, :contact_type) do
      :phone ->
        validate_format(changeset, :contact, @phone_format,
          message: "must be a Zambian number, for example 971234567"
        )

      :email ->
        changeset
        |> validate_format(:contact, @email_format, message: "must be a valid email")
        |> validate_length(:contact, max: 160)

      _other ->
        changeset
    end
  end

  defp trim(nil), do: nil
  defp trim(value) when is_binary(value), do: String.trim(value)

  defp blank_to_nil(nil), do: nil

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end
end
