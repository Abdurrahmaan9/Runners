defmodule RunnersWeb.ContactController do
  use RunnersWeb, :controller

  alias Runners.Auth.Guardian
  alias Runners.Contact
  alias Runners.Tasks
  alias RunnersWeb.ContactJSON
  alias RunnersWeb.Realtime

  action_fallback RunnersWeb.FallbackController

  def show(conn, %{"id" => id}) do
    with {:ok, task} <- Tasks.fetch_task(id),
         {:ok, details} <- Contact.details(task, current_user(conn)) do
      json(conn, %{data: details})
    end
  end

  def index(conn, %{"id" => id}) do
    with {:ok, task} <- Tasks.fetch_task(id),
         {:ok, messages} <- Contact.list_messages(task, current_user(conn)) do
      json(conn, %{data: Enum.map(messages, &ContactJSON.message/1)})
    end
  end

  def create(conn, %{"id" => id} = params) do
    user = current_user(conn)

    with {:ok, task} <- Tasks.fetch_task(id),
         {:ok, message} <- Contact.send_message(task, user, params) do
      Realtime.broadcast_chat_message(task, user, message)

      conn
      |> put_status(:created)
      |> json(%{data: ContactJSON.message(message)})
    end
  end

  defp current_user(conn), do: Guardian.Plug.current_resource(conn)
end
