defmodule Runners.Schedules.Schedule do
  @moduledoc "A repeating errand, such as weekly groceries."

  use Ecto.Schema

  alias Runners.Accounts.User

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @frequencies [:daily, :weekly, :biweekly, :monthly]

  schema "errand_schedules" do
    field :frequency, Ecto.Enum, values: @frequencies
    field :starts_at, :utc_datetime
    field :next_at, :utc_datetime
    field :active, :boolean, default: true
    field :template, :map, redact: true
    field :dropoff_photo, :binary, redact: true
    field :voice_note, :binary, redact: true
    field :voice_note_seconds, :integer

    belongs_to :requester, User

    timestamps(type: :utc_datetime)
  end

  def parse_frequency(value) when is_binary(value) do
    case Enum.find(@frequencies, &(Atom.to_string(&1) == value)) do
      nil -> {:error, :invalid_repeat}
      frequency -> {:ok, frequency}
    end
  end

  def parse_frequency(_value), do: {:error, :invalid_repeat}

  @doc "The first occurrence after `after_at`."
  def following(frequency, %DateTime{} = starts_at, %DateTime{} = after_at) do
    case frequency do
      :monthly ->
        months = (after_at.year - starts_at.year) * 12 + after_at.month - starts_at.month
        candidate = add_months(starts_at, max(months, 1))

        if DateTime.compare(candidate, after_at) == :gt,
          do: candidate,
          else: add_months(starts_at, max(months, 1) + 1)

      _ ->
        step = %{daily: 1, weekly: 7, biweekly: 14}[frequency] * 86_400
        elapsed = max(DateTime.diff(after_at, starts_at), 0)
        DateTime.add(starts_at, (div(elapsed, step) + 1) * step)
    end
  end

  defp add_months(starts_at, months) do
    index = starts_at.year * 12 + starts_at.month - 1 + months
    year = div(index, 12)
    month = rem(index, 12) + 1
    day = min(starts_at.day, Calendar.ISO.days_in_month(year, month))
    %{starts_at | year: year, month: month, day: day}
  end
end
