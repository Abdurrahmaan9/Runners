defmodule RunnersWeb.TaskController do
  use RunnersWeb, :controller

  alias Runners.Auth.Guardian
  alias Runners.Tasks
  alias Runners.Tasks.Status
  alias RunnersWeb.Realtime

  action_fallback RunnersWeb.FallbackController

  def index(conn, params) do
    user = current_user(conn)

    with {:ok, opts} <- list_opts(params) do
      tasks = Tasks.list_tasks(user, opts)
      render(conn, :index, tasks: tasks)
    end
  end

  def show(conn, %{"id" => id}) do
    user = current_user(conn)

    with {:ok, task} <- Tasks.fetch_task(id),
         :ok <- ensure_visible(task, user) do
      render(conn, :show, task: task)
    end
  end

  def create(conn, params) do
    with {:ok, task} <- Tasks.create_task(current_user(conn), params) do
      Realtime.broadcast_posted_task(task)

      conn
      |> put_status(:created)
      |> render(:show, task: task)
    end
  end

  def update(conn, %{"id" => id} = params) do
    attrs = Map.delete(params, "id")

    with {:ok, task} <- Tasks.fetch_task(id),
         {:ok, task} <- Tasks.update_task(task, current_user(conn), attrs) do
      Realtime.broadcast_task_updated(task)
      render(conn, :show, task: task)
    end
  end

  def delete(conn, %{"id" => id}) do
    with {:ok, task} <- Tasks.fetch_task(id),
         :ok <- Tasks.delete_task(task, current_user(conn)) do
      send_resp(conn, :no_content, "")
    end
  end

  def accept(conn, %{"id" => id} = params) do
    with {:ok, task} <- Tasks.accept_task(id, current_user(conn), params["price"]) do
      Realtime.broadcast_task_updated(task)
      render(conn, :show, task: task)
    end
  end

  def price_quote(conn, params) do
    with {:ok, quoted} <- Tasks.quote_price(params, current_user(conn)) do
      json(conn, %{data: RunnersWeb.TaskJSON.price_quote(quoted)})
    end
  end

  def counter(conn, %{"id" => id} = params) do
    user = current_user(conn)

    with {:ok, task} <- Tasks.fetch_task(id),
         :ok <- ensure_visible(task, user),
         {:ok, task, offer} <- Tasks.counter_offer(task, user, params["amount"]) do
      Realtime.broadcast_price_event(task, task.requester_id, "counter_offer", offer.amount,
        runner_name: user.full_name
      )

      render(conn, :show, task: task)
    end
  end

  def accept_offer(conn, %{"id" => id, "offer_id" => offer_id} = params) do
    with {:ok, task} <- Tasks.fetch_task(id),
         {:ok, task} <- Tasks.accept_offer(task, current_user(conn), offer_id, params["amount"]) do
      Realtime.broadcast_task_updated(task, quiet: true)
      Realtime.broadcast_price_event(task, task.runner_id, "offer_accepted", task.estimated_cost)
      render(conn, :show, task: task)
    end
  end

  def drop_offer(conn, %{"id" => id, "offer_id" => offer_id}) do
    user = current_user(conn)

    with {:ok, task} <- Tasks.fetch_task(id),
         :ok <- ensure_visible(task, user),
         {:ok, task, offer} <- Tasks.drop_offer(task, user, offer_id) do
      if offer.status == :declined do
        Realtime.broadcast_price_event(task, offer.runner_id, "offer_declined", offer.amount)
      else
        Realtime.broadcast_task_updated(task, quiet: true)
      end

      render(conn, :show, task: task)
    end
  end

  def tip(conn, %{"id" => id} = params) do
    with {:ok, task} <- Tasks.fetch_task(id),
         {:ok, task} <- Tasks.tip(task, current_user(conn), params["amount"]) do
      Realtime.broadcast_task_updated(task, quiet: true)
      Realtime.broadcast_price_event(task, task.runner_id, "tip", task.tip_amount)
      render(conn, :show, task: task)
    end
  end

  def update_status(conn, %{"id" => id, "status" => status} = params) do
    user = current_user(conn)

    with {:ok, task} <- Tasks.fetch_task(id) do
      if params["replay"] == true and Tasks.already_advanced?(task, user, status) do
        render(conn, :show, task: task)
      else
        with {:ok, task} <- Tasks.advance_task(task, user, status, params["handover_pin"]) do
          Realtime.broadcast_task_updated(task)
          render(conn, :show, task: task)
        end
      end
    end
  end

  def update_status(conn, _params) do
    conn
    |> put_status(:unprocessable_entity)
    |> put_view(json: RunnersWeb.ErrorJSON)
    |> render(:error, code: "VALIDATION_ERROR", message: "status is required")
  end

  def cancel(conn, %{"id" => id}) do
    with {:ok, task} <- Tasks.fetch_task(id),
         {:ok, task} <- Tasks.cancel_task(task, current_user(conn)) do
      Realtime.broadcast_task_updated(task)
      render(conn, :show, task: task)
    end
  end

  def media(conn, %{"id" => id, "kind" => kind}) do
    user = current_user(conn)

    with {:ok, task} <- Tasks.fetch_task(id),
         :ok <- ensure_visible(task, user),
         {:ok, media} <- Tasks.fetch_media(task, user, kind) do
      render(conn, :media, media: media)
    end
  end

  def proof(conn, %{"id" => id, "kind" => kind} = params) do
    with {:ok, task} <- Tasks.fetch_task(id),
         {:ok, task} <- Tasks.put_proof(task, current_user(conn), kind, params) do
      Realtime.broadcast_task_updated(task, quiet: true)
      render(conn, :show, task: task)
    end
  end

  def queue(conn, %{"id" => id} = params) do
    with {:ok, task} <- Tasks.fetch_task(id),
         {:ok, task} <- Tasks.update_queue(task, current_user(conn), params["queue_ahead"]) do
      Realtime.broadcast_task_updated(task, quiet: true)
      render(conn, :show, task: task)
    end
  end

  def handover(conn, %{"id" => id}) do
    with {:ok, task} <- Tasks.fetch_task(id),
         {:ok, handover} <- Tasks.handover_pin(task, current_user(conn)) do
      conn
      |> put_resp_header("cache-control", "no-store")
      |> json(%{data: handover})
    end
  end

  def reset_handover(conn, %{"id" => id}) do
    user = current_user(conn)

    with {:ok, task} <- Tasks.fetch_task(id),
         {:ok, task} <- Tasks.reset_handover_pin(task, user),
         {:ok, handover} <- Tasks.handover_pin(task, user) do
      conn
      |> put_resp_header("cache-control", "no-store")
      |> json(%{data: handover})
    end
  end

  def recipient(conn, %{"id" => id}) do
    with {:ok, task} <- Tasks.fetch_task(id),
         {:ok, details} <- Runners.Recipients.details(task, current_user(conn)) do
      conn
      |> put_resp_header("cache-control", "no-store")
      |> json(%{data: recipient_data(details)})
    end
  end

  def update_recipient(conn, %{"id" => id} = params) do
    user = current_user(conn)
    attrs = Map.take(params, ["recipient_name", "recipient_phone", "recipient_channel"])

    with {:ok, task} <- Tasks.fetch_task(id),
         {:ok, task} <- Runners.Recipients.set(task, user, attrs),
         {:ok, details} <- Runners.Recipients.details(task, user) do
      conn
      |> put_resp_header("cache-control", "no-store")
      |> json(%{data: recipient_data(details)})
    end
  end

  defp recipient_data(%{task: %{recipient_phone: nil}}), do: %{recipient: nil}

  defp recipient_data(%{task: task, updates: updates}) do
    %{
      recipient: %{
        name: task.recipient_name,
        phone: task.recipient_phone,
        channel: task.recipient_channel,
        path: "/track/#{task.recipient_token}",
        link: Runners.Recipients.link(task),
        automatic: Runners.Messaging.configured?(task.recipient_channel),
        message:
          if(task.status != :posted and task.runner_id,
            do: Runners.Recipients.message(task, task.status)
          ),
        updates:
          Enum.map(updates, fn u ->
            %{status: u.task_status, state: u.state, channel: u.channel, at: u.updated_at}
          end)
      }
    }
  end

  defp list_opts(params) do
    case params["status"] do
      nil ->
        {:ok, []}

      "" ->
        {:ok, []}

      status ->
        case Status.parse(status) do
          {:ok, parsed} -> {:ok, [status: parsed]}
          :error -> {:error, :invalid_status_filter}
        end
    end
  end

  defp ensure_visible(task, user) do
    if Tasks.visible?(task, user), do: :ok, else: {:error, :task_not_found}
  end

  defp current_user(conn), do: Guardian.Plug.current_resource(conn)
end
