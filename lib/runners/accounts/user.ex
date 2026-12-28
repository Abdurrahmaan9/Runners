defmodule Runners.Accounts.User do
  @moduledoc """
  A person on the platform. Phone numbers are stored in E.164 with the
  Zambian prefix +260. Passwords are stored only as a bcrypt hash.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @roles [:requester, :runner, :admin]
  @public_roles [:requester, :runner]
  @phone_format ~r/^\+[1-9]\d{7,14}$/

  schema "users" do
    field :phone_number, :string
    field :full_name, :string
    field :password, :string, virtual: true, redact: true
    field :password_hash, :string, redact: true
    field :role, Ecto.Enum, values: @roles
    field :is_verified, :boolean, default: false
    field :blocked, :boolean, default: false
    field :referral_code, :string
    field :referral_rewarded_at, :utc_datetime
    field :runner_kind, Ecto.Enum, values: [:standard, :student, :community], default: :standard
    field :runner_group, :string
    field :availability, {:array, :string}, default: []
    field :business_name, :string
    field :business_kind, Ecto.Enum, values: [:shop, :whatsapp, :facebook, :other]
    field :business_address, :string
    field :business_landmark, :string
    field :business_lat, :float
    field :business_lng, :float

    belongs_to :referred_by, __MODULE__
    has_one :runner_profile, Runners.Accounts.RunnerProfile

    timestamps(type: :utc_datetime)
  end

  @availability ~w(mornings afternoons evenings weekends)
  @business_fields [
    :business_name,
    :business_kind,
    :business_address,
    :business_landmark,
    :business_lat,
    :business_lng
  ]

  def business?(%__MODULE__{business_name: name}), do: is_binary(name)

  @doc "Whether a runner is a student, a community runner, or neither."
  def community_changeset(user, attrs) do
    changeset =
      user
      |> cast(attrs, [:runner_kind, :runner_group, :availability])
      |> validate_required([:runner_kind])
      |> update_change(:runner_group, &trim/1)
      |> validate_length(:runner_group, min: 2, max: 80)
      |> validate_change(:availability, fn :availability, slots ->
        if is_list(slots) and Enum.all?(slots, &(&1 in @availability)),
          do: [],
          else: [availability: "is invalid"]
      end)
      |> update_change(:availability, &Enum.uniq/1)

    if get_field(changeset, :runner_kind) in [:student, :community],
      do: validate_required(changeset, [:runner_group]),
      else: put_change(changeset, :runner_group, nil)
  end

  def business_changeset(user, attrs) do
    changeset =
      user
      |> cast(attrs, @business_fields)
      |> update_change(:business_name, &trim/1)
      |> update_change(:business_address, &trim/1)
      |> update_change(:business_landmark, &trim/1)
      |> validate_required([:business_name, :business_kind])
      |> validate_length(:business_name, min: 2, max: 80)
      |> validate_length(:business_address, min: 3, max: 300)
      |> validate_length(:business_landmark, max: 200)

    if is_nil(get_field(changeset, :business_lat)),
      do: changeset,
      else: validate_required(changeset, [:business_address])
  end

  def clear_business_changeset(user) do
    change(user, Map.new(@business_fields, &{&1, nil}))
  end

  def roles, do: @roles
  def public_roles, do: @public_roles

  @doc """
  Stores a Zambian number as E.164.

  `971234567`, `0971234567`, and `+260 97 123 4567` all become `+260971234567`.
  A leading trunk zero is dropped before the +260 prefix is applied.
  """
  def normalize_phone(phone) when is_binary(phone) do
    compact =
      phone
      |> String.trim()
      |> String.replace(~r/[\s-]/, "")

    local =
      cond do
        String.starts_with?(compact, "+260") ->
          String.replace_prefix(compact, "+260", "")

        String.starts_with?(compact, "260") and String.length(compact) > 11 ->
          String.replace_prefix(compact, "260", "")

        true ->
          compact
      end

    "+260" <> String.trim_leading(local, "0")
  end

  def normalize_phone(phone), do: phone

  @doc """
  Public registration. Admin accounts are not created through this changeset.
  """
  def registration_changeset(user, attrs) do
    user
    |> cast(attrs, [:phone_number, :full_name, :role, :password])
    |> validate_required([:phone_number, :full_name, :role, :password])
    |> shared_validations()
    |> validate_inclusion(:role, @public_roles, message: "must be requester or runner")
  end

  @doc """
  Admin edit of a requester or runner. Password is optional.
  """
  def admin_update_changeset(user, attrs) do
    user
    |> cast(attrs, [:phone_number, :full_name, :role, :password])
    |> validate_required([:phone_number, :full_name, :role])
    |> shared_validations()
    |> validate_inclusion(:role, @public_roles, message: "must be requester or runner")
  end

  @doc """
  Internal changeset used by seeds and admin tooling. Allows the admin role.
  """
  def changeset(user, attrs) do
    user
    |> cast(attrs, [:phone_number, :full_name, :role, :is_verified, :password])
    |> validate_required([:phone_number, :full_name, :role, :password])
    |> shared_validations()
    |> validate_inclusion(:role, @roles)
  end

  defp shared_validations(changeset) do
    changeset
    |> update_change(:phone_number, &normalize_phone/1)
    |> update_change(:full_name, &trim/1)
    |> validate_format(:phone_number, @phone_format,
      message: "must be a Zambian number, for example 971234567"
    )
    |> validate_length(:full_name, min: 2, max: 120)
    |> validate_length(:password, min: 8, max: 72)
    |> unique_constraint(:phone_number, message: "is already registered")
    |> hash_password()
  end

  defp hash_password(changeset) do
    password = get_change(changeset, :password)

    if password && changeset.valid? do
      put_change(changeset, :password_hash, Bcrypt.hash_pwd_salt(password))
    else
      changeset
    end
  end

  defp trim(nil), do: nil
  defp trim(value) when is_binary(value), do: String.trim(value)
end
