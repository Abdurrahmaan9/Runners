defmodule RunnersWeb.ScheduleController do
  use RunnersWeb, :controller

  alias Runners.Auth.Guardian
  alias Runners.Schedules

  action_fallback RunnersWeb.FallbackController

  def index(conn, _params) do
    schedules = conn |> user() |> Schedules.list() |> Enum.map(&data/1)
    json(conn, %{data: schedules})
  end

  def update(conn, %{"id" => id, "active" => active}) when is_boolean(active) do
    with {:ok, schedule} <- Schedules.set_active(user(conn), id, active) do
      json(conn, %{data: data(schedule)})
    end
  end

  def update(conn, _params) do
    conn
    |> put_status(:unprocessable_entity)
    |> put_view(json: RunnersWeb.ErrorJSON)
    |> render(:error, code: "VALIDATION_ERROR", message: "active must be true or false")
  end

  def delete(conn, %{"id" => id}) do
    with :ok <- Schedules.delete(user(conn), id) do
      send_resp(conn, :no_content, "")
    end
  end

  defp data(schedule) do
    %{
      id: schedule.id,
      frequency: schedule.frequency,
      starts_at: schedule.starts_at,
      next_at: schedule.next_at,
      active: schedule.active,
      title: schedule.template["title"],
      task_type: schedule.template["task_type"],
      pickup_address: schedule.template["pickup_address"],
      estimated_cost: schedule.template["estimated_cost"]
    }
  end

  defp user(conn), do: Guardian.Plug.current_resource(conn)
end
