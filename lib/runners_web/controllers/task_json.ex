defmodule RunnersWeb.TaskJSON do
  @moduledoc false

  alias Runners.Accounts.User
  alias Runners.Geospatial.Point
  alias Runners.Tasks.Task

  def index(%{tasks: tasks}) do
    %{data: Enum.map(tasks, &data/1)}
  end

  def show(%{task: task}) do
    %{data: data(task)}
  end

  def media(%{media: media}) do
    %{
      data: %{
        kind: media.kind,
        content_type: media.content_type,
        data: Base.encode64(media.data),
        duration_seconds: media.duration_seconds
      }
    }
  end

  def data(%Task{} = task) do
    %{
      id: task.id,
      requester_id: task.requester_id,
      runner_id: task.runner_id,
      requester: party(task.requester),
      runner: party(task.runner),
      title: task.title,
      description: task.description,
      task_type: task.task_type,
      status: task.status,
      pickup_address: task.pickup_address,
      pickup_location: Point.from_coords(task.pickup_lat, task.pickup_lng),
      dropoff_address: task.dropoff_address,
      dropoff_location: Point.from_coords(task.dropoff_lat, task.dropoff_lng),
      estimated_cost: format_cost(task.estimated_cost),
      pickup_landmark: task.pickup_landmark,
      dropoff_landmark: task.dropoff_landmark,
      dropoff_photo_version: task.dropoff_photo_version,
      voice_note_version: task.voice_note_version,
      voice_note_seconds: task.voice_note_seconds,
      proof_pickup_version: task.proof_pickup_version,
      proof_receipt_version: task.proof_receipt_version,
      proof_dropoff_version: task.proof_dropoff_version,
      sharing: Runners.Safety.sharing?(task),
      has_recipient: is_binary(task.recipient_phone),
      inserted_at: task.inserted_at,
      updated_at: task.updated_at
    }
  end

  defp party(%User{} = user) do
    %{id: user.id, full_name: user.full_name, is_verified: user.is_verified}
  end

  defp party(%Ecto.Association.NotLoaded{}), do: nil
  defp party(nil), do: nil

  defp format_cost(nil), do: nil
  defp format_cost(%Decimal{} = cost), do: Decimal.to_string(cost, :normal)
end
