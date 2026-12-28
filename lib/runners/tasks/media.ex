defmodule Runners.Tasks.Media do
  @moduledoc """
  A drop-off photo or voice note attached to a task.
  """

  use Ecto.Schema

  alias Runners.Tasks.Task

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @kinds [:dropoff_photo, :voice_note]
  @proof_kinds [:proof_pickup, :proof_receipt, :proof_dropoff]
  @max_bytes 2_000_000
  @max_voice_seconds 60

  schema "task_media" do
    field :kind, Ecto.Enum, values: @kinds ++ @proof_kinds
    field :content_type, :string
    field :data, :binary, redact: true
    field :duration_seconds, :integer

    belongs_to :task, Task

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def kinds, do: @kinds

  def parse_kind(kind) do
    case Enum.find(@kinds ++ @proof_kinds, &(Atom.to_string(&1) == kind)) do
      nil -> {:error, :not_found}
      found -> {:ok, found}
    end
  end

  def parse_proof_kind(kind) do
    case Enum.find(@proof_kinds, &(Atom.to_string(&1) == kind)) do
      nil -> {:error, :not_found}
      found -> {:ok, found}
    end
  end

  @doc "Decodes a base64 photo and checks that it is a supported image."
  def decode_photo(encoded) do
    with {:ok, media} <- build(:dropoff_photo, %{"data" => encoded}) do
      {:ok, media.data}
    end
  end

  @doc """
  Pulls media changes out of task params.

  A missing key leaves the stored media alone, `nil` removes it, and a map
  with base64 `data` replaces it.
  """
  def take_changes(attrs) do
    Enum.reduce_while(@kinds, {:ok, attrs, []}, fn kind, {:ok, attrs, changes} ->
      key = Atom.to_string(kind)

      case Map.fetch(attrs, key) do
        :error ->
          {:cont, {:ok, attrs, changes}}

        {:ok, nil} ->
          {:cont, {:ok, Map.delete(attrs, key), [{kind, nil} | changes]}}

        {:ok, value} ->
          case build(kind, value) do
            {:ok, media} -> {:cont, {:ok, Map.delete(attrs, key), [{kind, media} | changes]}}
            {:error, reason} -> {:halt, {:error, reason}}
          end
      end
    end)
  end

  def build(kind, %{"data" => encoded} = params) when is_binary(encoded) do
    with true <- byte_size(encoded) <= div(@max_bytes, 3) * 4 + 8,
         {:ok, data} <- Base.decode64(encoded),
         true <- byte_size(data) > 0 and byte_size(data) <= @max_bytes,
         {:ok, content_type} <- sniff(kind, data),
         {:ok, seconds} <- duration(kind, params["duration_seconds"]) do
      {:ok,
       %__MODULE__{
         id: Ecto.UUID.generate(),
         kind: kind,
         content_type: content_type,
         data: data,
         duration_seconds: seconds
       }}
    else
      _ -> {:error, :invalid_media}
    end
  end

  def build(_kind, _params), do: {:error, :invalid_media}

  def image_type(<<0xFF, 0xD8, 0xFF, _::binary>>), do: {:ok, "image/jpeg"}

  def image_type(<<0x89, "PNG", 0x0D, 0x0A, 0x1A, 0x0A, _::binary>>), do: {:ok, "image/png"}

  def image_type(<<"RIFF", _::binary-size(4), "WEBP", _::binary>>), do: {:ok, "image/webp"}

  def image_type(_data), do: :error

  defp sniff(kind, data) when kind != :voice_note, do: image_type(data)

  defp sniff(:voice_note, <<_::binary-size(4), "ftyp", _::binary>>), do: {:ok, "audio/mp4"}

  defp sniff(:voice_note, <<"RIFF", _::binary-size(4), "WAVE", _::binary>>),
    do: {:ok, "audio/wav"}

  defp sniff(_kind, _data), do: :error

  defp duration(:voice_note, seconds)
       when is_integer(seconds) and seconds >= 1 and seconds <= @max_voice_seconds,
       do: {:ok, seconds}

  defp duration(:voice_note, _seconds), do: :error
  defp duration(_kind, _seconds), do: {:ok, nil}
end
