defmodule Runners.Tasks.Task do
  @moduledoc """
  An errand posted by a requester and optionally claimed by a runner.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias Runners.Accounts.User

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @task_types [:store_pickup, :delivery, :home_chore, :queue_sitting, :top_up]
  @single_stop [:home_chore, :queue_sitting, :top_up]
  @max_cost Decimal.new("10000000")
  @max_schedule_days 90

  @kind_fields %{
    store_pickup: [:budget_cap],
    delivery: [:item_kind, :return_signed],
    home_chore: [],
    queue_sitting: [:queue_place, :max_wait_minutes],
    top_up: [:topup_kind, :topup_provider, :topup_account, :topup_amount]
  }
  @all_kind_fields @kind_fields |> Map.values() |> List.flatten()

  schema "tasks" do
    field :title, :string
    field :description, :string
    field :task_type, Ecto.Enum, values: @task_types
    field :status, Ecto.Enum, values: Runners.Tasks.Status.statuses(), default: :posted
    field :pickup_address, :string
    field :pickup_lat, :float
    field :pickup_lng, :float
    field :dropoff_address, :string
    field :dropoff_lat, :float
    field :dropoff_lng, :float
    field :estimated_cost, :decimal
    field :pickup_landmark, :string
    field :dropoff_landmark, :string
    field :dropoff_photo_version, :binary_id
    field :voice_note_version, :binary_id
    field :voice_note_seconds, :integer
    field :handover_pin, :string, redact: true
    field :handover_attempts, :integer, default: 0
    field :proof_pickup_version, :binary_id
    field :proof_receipt_version, :binary_id
    field :proof_dropoff_version, :binary_id
    field :share_token, :string, redact: true
    field :share_expires_at, :utc_datetime
    field :recipient_name, :string
    field :recipient_phone, :string, redact: true
    field :recipient_channel, Ecto.Enum, values: [:sms, :whatsapp]
    field :recipient_token, :string, redact: true
    field :budget_cap, :decimal
    field :amount_spent, :decimal

    field :queue_place, Ecto.Enum, values: [:bank, :zra, :immigration, :clinic, :utility, :other]

    field :max_wait_minutes, :integer
    field :queue_ahead, :integer
    field :queue_updated_at, :utc_datetime
    field :topup_kind, Ecto.Enum, values: [:electricity, :airtime]
    field :topup_provider, Ecto.Enum, values: [:zesco, :airtel, :mtn, :zamtel]
    field :topup_account, :string, redact: true
    field :topup_amount, :decimal
    field :topup_reference, :string, redact: true
    field :item_kind, Ecto.Enum, values: [:document, :parcel]
    field :return_signed, :boolean, default: false
    field :scheduled_for, :utc_datetime
    field :dispatched_at, :utc_datetime
    field :pricing_mode, Ecto.Enum, values: [:fixed, :offer]
    field :fixed_price, :decimal
    field :distance_km, :float
    field :tip_amount, :decimal
    field :tipped_at, :utc_datetime
    field :completed_at, :utc_datetime
    field :preferred_runner_kind, Ecto.Enum, values: [:student, :community]
    field :order_reference, :string
    field :business_discount, :decimal

    has_many :price_offers, Runners.Pricing.PriceOffer
    belongs_to :requester, User
    belongs_to :runner, User
    belongs_to :schedule, Runners.Schedules.Schedule

    timestamps(type: :utc_datetime)
  end

  def task_types, do: @task_types

  def single_stop?(type), do: type in @single_stop

  @doc "Fields a requester fills in, copied into each repeat of an errand."
  def template_fields do
    [
      :title,
      :description,
      :task_type,
      :pickup_address,
      :pickup_lat,
      :pickup_lng,
      :dropoff_address,
      :dropoff_lat,
      :dropoff_lng,
      :estimated_cost,
      :pricing_mode,
      :preferred_runner_kind,
      :pickup_landmark,
      :dropoff_landmark,
      :recipient_name,
      :recipient_phone,
      :recipient_channel
    ] ++ @all_kind_fields
  end

  def changeset(task, attrs, media_changes \\ [], opts \\ []) do
    task
    |> cast(
      attrs,
      @all_kind_fields ++
        [
          :scheduled_for,
          :preferred_runner_kind,
          :order_reference,
          :title,
          :description,
          :task_type,
          :pickup_address,
          :pickup_lat,
          :pickup_lng,
          :dropoff_address,
          :dropoff_lat,
          :dropoff_lng,
          :estimated_cost,
          :pickup_landmark,
          :dropoff_landmark,
          :recipient_name,
          :recipient_phone,
          :recipient_channel
        ]
    )
    |> put_recipient()
    |> put_media(media_changes)
    |> validate_description()
    |> fill_single_stop()
    |> validate_kind()
    |> validate_schedule()
    |> Runners.Pricing.apply_price(pricing_attrs(attrs), opts)
    |> validate_required([
      :title,
      :task_type,
      :pickup_address,
      :dropoff_address,
      :dropoff_lat,
      :dropoff_lng,
      :estimated_cost
    ])
    |> update_change(:title, &trim/1)
    |> update_change(:description, &trim/1)
    |> update_change(:pickup_address, &trim/1)
    |> update_change(:dropoff_address, &trim/1)
    |> update_change(:pickup_landmark, &trim/1)
    |> update_change(:dropoff_landmark, &trim/1)
    |> validate_length(:title, min: 3, max: 140)
    |> validate_length(:description, max: 5_000)
    |> validate_length(:pickup_address, min: 3, max: 300)
    |> validate_length(:dropoff_address, min: 3, max: 300)
    |> update_change(:order_reference, &trim/1)
    |> validate_length(:order_reference, max: 60)
    |> validate_length(:pickup_landmark, max: 200)
    |> validate_length(:dropoff_landmark, max: 200)
    |> validate_number(:estimated_cost,
      greater_than_or_equal_to: 0,
      less_than_or_equal_to: @max_cost
    )
    |> unique_constraint([:schedule_id, :scheduled_for])
    |> foreign_key_constraint(:requester_id)
    |> foreign_key_constraint(:runner_id)
  end

  defp pricing_attrs(attrs) do
    Map.new([:pricing_mode, :estimated_cost], fn key ->
      name = Atom.to_string(key)
      {name, Map.get(attrs, name, Map.get(attrs, key))}
    end)
  end

  defp fill_single_stop(changeset) do
    if get_field(changeset, :task_type) in @single_stop do
      [
        pickup_address: :dropoff_address,
        pickup_lat: :dropoff_lat,
        pickup_lng: :dropoff_lng,
        pickup_landmark: :dropoff_landmark
      ]
      |> Enum.reduce(changeset, fn {from, to}, acc ->
        value = get_field(acc, from)

        if not is_nil(value) and (is_nil(get_field(acc, to)) or changed?(acc, from)) and
             not changed?(acc, to),
           do: put_change(acc, to, value),
           else: acc
      end)
    else
      changeset
    end
  end

  defp validate_kind(changeset) do
    type = get_field(changeset, :task_type)
    keep = Map.get(@kind_fields, type, [])

    changeset =
      Enum.reduce(@all_kind_fields -- keep, changeset, fn
        :return_signed, acc -> put_change(acc, :return_signed, false)
        field, acc -> put_change(acc, field, nil)
      end)

    validate_kind(changeset, type)
  end

  defp validate_kind(changeset, :store_pickup), do: validate_amount(changeset, :budget_cap)

  defp validate_kind(changeset, :delivery) do
    changeset =
      if is_nil(get_field(changeset, :item_kind)),
        do: put_change(changeset, :item_kind, :parcel),
        else: changeset

    if get_field(changeset, :item_kind) == :document and
         get_field(changeset, :return_signed) == true,
       do: changeset,
       else: put_change(changeset, :return_signed, false)
  end

  defp validate_kind(changeset, :queue_sitting) do
    changeset
    |> validate_required([:queue_place])
    |> validate_number(:max_wait_minutes,
      greater_than_or_equal_to: 15,
      less_than_or_equal_to: 720
    )
  end

  defp validate_kind(changeset, :top_up) do
    changeset =
      changeset
      |> validate_required([:topup_kind, :topup_account, :topup_amount])
      |> validate_amount(:topup_amount)

    case get_field(changeset, :topup_kind) do
      :electricity ->
        changeset
        |> put_change(:topup_provider, :zesco)
        |> update_change(:topup_account, &String.replace(&1 || "", ~r/[\s-]/, ""))
        |> validate_format(:topup_account, ~r/^\d{6,20}$/, message: "must be a meter number")

      :airtime ->
        changeset
        |> validate_required([:topup_provider])
        |> validate_inclusion(:topup_provider, [:airtel, :mtn, :zamtel])
        |> update_change(:topup_account, &User.normalize_phone/1)
        |> validate_format(:topup_account, ~r/^\+260\d{9}$/,
          message: "must be a Zambian number, for example 971234567"
        )

      _ ->
        changeset
    end
  end

  defp validate_kind(changeset, _type), do: changeset

  defp validate_amount(changeset, field) do
    validate_number(changeset, field, greater_than: 0, less_than_or_equal_to: @max_cost)
  end

  defp validate_schedule(changeset) do
    validate_change(changeset, :scheduled_for, fn :scheduled_for, at ->
      now = DateTime.utc_now()

      cond do
        DateTime.diff(at, now) < -300 ->
          [scheduled_for: "must be in the future"]

        DateTime.diff(at, now) > @max_schedule_days * 86_400 ->
          [scheduled_for: "must be within #{@max_schedule_days} days"]

        true ->
          []
      end
    end)
  end

  @doc "Sets or clears the person who receives SMS or WhatsApp updates."
  def recipient_changeset(task, attrs) do
    task
    |> cast(attrs, [:recipient_name, :recipient_phone, :recipient_channel])
    |> put_recipient()
  end

  defp put_recipient(changeset) do
    changeset =
      changeset
      |> update_change(:recipient_name, &trim/1)
      |> update_change(:recipient_phone, &User.normalize_phone/1)
      |> validate_length(:recipient_name, max: 120)
      |> validate_format(:recipient_phone, ~r/^\+260\d{9}$/,
        message: "must be a Zambian number, for example 971234567"
      )

    cond do
      is_nil(get_field(changeset, :recipient_phone)) ->
        changeset
        |> put_change(:recipient_name, nil)
        |> put_change(:recipient_channel, nil)
        |> put_change(:recipient_token, nil)

      changed?(changeset, :recipient_phone) or is_nil(get_field(changeset, :recipient_token)) ->
        token = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

        changeset
        |> put_change(:recipient_token, token)
        |> default_channel()

      true ->
        default_channel(changeset)
    end
  end

  defp default_channel(changeset) do
    if is_nil(get_field(changeset, :recipient_channel)),
      do: put_change(changeset, :recipient_channel, :sms),
      else: changeset
  end

  defp put_media(changeset, changes) do
    Enum.reduce(changes, changeset, fn
      {:dropoff_photo, nil}, acc ->
        put_change(acc, :dropoff_photo_version, nil)

      {:dropoff_photo, media}, acc ->
        put_change(acc, :dropoff_photo_version, media.id)

      {:voice_note, nil}, acc ->
        acc
        |> put_change(:voice_note_version, nil)
        |> put_change(:voice_note_seconds, nil)

      {:voice_note, media}, acc ->
        acc
        |> put_change(:voice_note_version, media.id)
        |> put_change(:voice_note_seconds, media.duration_seconds)
    end)
  end

  # A recorded voice note can stand in for typed instructions.
  defp validate_description(changeset) do
    if is_nil(get_field(changeset, :voice_note_version)) do
      validate_required(changeset, [:description])
    else
      case get_field(changeset, :description) do
        nil -> put_change(changeset, :description, "")
        _description -> changeset
      end
    end
  end

  defp trim(nil), do: nil
  defp trim(value) when is_binary(value), do: String.trim(value)
end
