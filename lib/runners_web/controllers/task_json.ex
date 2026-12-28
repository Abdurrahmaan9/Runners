defmodule RunnersWeb.TaskJSON do
  @moduledoc false

  alias Runners.Accounts.User
  alias Runners.Geospatial.Point
  alias Runners.Pricing
  alias Runners.Tasks.Task

  def index(%{tasks: tasks} = assigns) do
    viewer = assigns[:viewer] || assigns[:conn]
    %{data: Enum.map(tasks, &data(&1, viewer_of(viewer)))}
  end

  def show(%{task: task} = assigns) do
    %{data: data(task, viewer_of(assigns[:viewer] || assigns[:conn]))}
  end

  defp viewer_of(%User{} = user), do: user
  defp viewer_of(%Plug.Conn{} = conn), do: Runners.Auth.Guardian.Plug.current_resource(conn)
  defp viewer_of(_), do: nil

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

  @doc "Task data. Top-up account details are masked unless `viewer` takes part."
  def data(%Task{} = task, viewer \\ nil) do
    private? = private_view?(task, viewer)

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
      pricing_mode: task.pricing_mode || :fixed,
      fixed_price: format_cost(task.fixed_price),
      distance_km: task.distance_km,
      tip_amount: if(private?, do: format_cost(task.tip_amount)),
      max_counter: if(negotiable?(task), do: format_cost(Pricing.max_counter(task))),
      max_tip:
        if(private? and task.status == :completed and is_nil(task.tip_amount),
          do: format_cost(Pricing.max_tip(task))
        ),
      price_offers: offers(task, viewer),
      business_discount: format_cost(task.business_discount),
      preferred_runner_kind: task.preferred_runner_kind,
      order_reference: task.order_reference,
      completed_at: task.completed_at,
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
      budget_cap: format_cost(task.budget_cap),
      amount_spent: format_cost(task.amount_spent),
      queue_place: task.queue_place,
      max_wait_minutes: task.max_wait_minutes,
      queue_ahead: task.queue_ahead,
      queue_updated_at: task.queue_updated_at,
      topup_kind: task.topup_kind,
      topup_provider: task.topup_provider,
      topup_account: if(private?, do: task.topup_account, else: mask(task.topup_account)),
      topup_amount: format_cost(task.topup_amount),
      topup_reference: if(private?, do: task.topup_reference),
      item_kind: task.item_kind,
      return_signed: task.return_signed,
      scheduled_for: task.scheduled_for,
      schedule_id: task.schedule_id,
      inserted_at: task.inserted_at,
      updated_at: task.updated_at
    }
  end

  def price_quote(quoted) do
    %{
      price: format_cost(quoted.price),
      discount: format_cost(quoted.discount),
      base: format_cost(quoted.base),
      distance_km: quoted.distance_km,
      min_offer: format_cost(quoted.min_offer),
      max_offer: format_cost(quoted.max_offer)
    }
  end

  defp negotiable?(%Task{status: :posted, pricing_mode: :offer}), do: true
  defp negotiable?(_task), do: false

  # The requester sees every counter offer; a runner sees only their own.
  defp offers(%Task{status: :posted, price_offers: offers} = task, %User{} = viewer)
       when is_list(offers) do
    all? = viewer.role == :admin or viewer.id == task.requester_id

    for offer <- offers, all? or offer.runner_id == viewer.id do
      %{
        id: offer.id,
        amount: format_cost(offer.amount),
        expires_at: offer.expires_at,
        runner: party(offer.runner)
      }
    end
  end

  defp offers(_task, _viewer), do: []

  defp private_view?(_task, %User{role: :admin}), do: true
  defp private_view?(task, %User{} = user), do: Runners.Tasks.participant?(task, user)
  defp private_view?(_task, _), do: false

  defp mask(nil), do: nil
  defp mask(account), do: "••••" <> String.slice(account, -3, 3)

  defp party(%User{} = user) do
    %{
      id: user.id,
      full_name: user.full_name,
      is_verified: user.is_verified,
      runner_kind: if(user.role == :runner, do: user.runner_kind),
      runner_group: if(user.role == :runner, do: user.runner_group),
      business_name: user.business_name
    }
  end

  defp party(%Ecto.Association.NotLoaded{}), do: nil
  defp party(nil), do: nil

  defp format_cost(nil), do: nil
  defp format_cost(%Decimal{} = cost), do: Decimal.to_string(cost, :normal)
end
