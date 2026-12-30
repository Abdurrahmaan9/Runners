defmodule RunnersWeb.FallbackController do
  @moduledoc false

  use RunnersWeb, :controller

  def call(conn, {:error, %Ecto.Changeset{} = changeset}) do
    conn
    |> put_status(:unprocessable_entity)
    |> put_view(json: RunnersWeb.ErrorJSON)
    |> render(:error, changeset: changeset)
  end

  def call(conn, {:error, :task_not_found}) do
    render_error(conn, :not_found, "NOT_FOUND", "Task does not exist")
  end

  def call(conn, {:error, :runner_profile_not_found}) do
    render_error(conn, :not_found, "NOT_FOUND", "Runner profile does not exist")
  end

  def call(conn, {:error, :not_found}) do
    render_error(conn, :not_found, "NOT_FOUND", "Resource does not exist")
  end

  def call(conn, {:error, :blocked}) do
    render_error(conn, :forbidden, "FORBIDDEN", "This account is blocked")
  end

  def call(conn, {:error, :invalid_credentials}) do
    render_error(conn, :unauthorized, "UNAUTHORIZED", "Phone number or password is incorrect")
  end

  def call(conn, {:error, :forbidden}) do
    render_error(conn, :forbidden, "FORBIDDEN", "You are not allowed to perform this action")
  end

  def call(conn, {:error, :conflict}) do
    render_error(conn, :conflict, "CONFLICT", "Task was already accepted")
  end

  def call(conn, {:error, :invalid_transition}) do
    render_error(conn, :conflict, "INVALID_TRANSITION", "Task cannot move to that status")
  end

  def call(conn, {:error, :invalid_admin_scope}) do
    render_error(
      conn,
      :unprocessable_entity,
      "VALIDATION_ERROR",
      "scope must be all, today, open, underway, completed, or cancelled"
    )
  end

  def call(conn, {:error, :invalid_admin_role}) do
    render_error(
      conn,
      :unprocessable_entity,
      "VALIDATION_ERROR",
      "role must be runner or requester"
    )
  end

  def call(conn, {:error, :invalid_status_filter}) do
    render_error(
      conn,
      :unprocessable_entity,
      "VALIDATION_ERROR",
      "status is not a valid task status"
    )
  end

  def call(conn, {:error, :invalid_coordinates}) do
    render_error(
      conn,
      :unprocessable_entity,
      "VALIDATION_ERROR",
      "Coordinates are out of bounds or missing"
    )
  end

  def call(conn, {:error, :invalid_radius}) do
    render_error(
      conn,
      :unprocessable_entity,
      "VALIDATION_ERROR",
      "radius_in_meters must be a whole number between 1 and 50000"
    )
  end

  def call(conn, {:error, :runner_offline}) do
    render_error(conn, :conflict, "CONFLICT", "Runner must be online to publish location")
  end

  def call(conn, {:error, :invalid_online_flag}) do
    render_error(
      conn,
      :unprocessable_entity,
      "VALIDATION_ERROR",
      "is_online must be true or false"
    )
  end

  def call(conn, {:error, :invalid_media}) do
    render_error(
      conn,
      :unprocessable_entity,
      "VALIDATION_ERROR",
      "Use a JPEG, PNG, or WebP photo or a voice note of up to 60 seconds, under 2 MB"
    )
  end

  def call(conn, {:error, :contact_unavailable}) do
    render_error(
      conn,
      :conflict,
      "CONTACT_UNAVAILABLE",
      "Calls and chat are available while the errand is underway"
    )
  end

  def call(conn, {:error, :verification_required}) do
    render_error(
      conn,
      :forbidden,
      "VERIFICATION_REQUIRED",
      "Verify your runner account before taking errands"
    )
  end

  def call(conn, {:error, :already_verified}) do
    render_error(conn, :conflict, "CONFLICT", "Your runner account is already verified")
  end

  def call(conn, {:error, :invalid_nrc}) do
    render_error(
      conn,
      :unprocessable_entity,
      "VALIDATION_ERROR",
      "Enter your NRC number like 123456/10/1"
    )
  end

  def call(conn, {:error, :invalid_vehicle}) do
    render_error(
      conn,
      :unprocessable_entity,
      "VALIDATION_ERROR",
      "Vehicle must be bike, motorbike or car"
    )
  end

  def call(conn, {:error, :invalid_review}) do
    render_error(
      conn,
      :unprocessable_entity,
      "VALIDATION_ERROR",
      "Approve, or reject with a reason of 3 to 200 characters"
    )
  end

  def call(conn, {:error, :proof_required}) do
    render_error(conn, :conflict, "PROOF_REQUIRED", "Add the required photo proof first")
  end

  def call(conn, {:error, :invalid_handover_pin}) do
    render_error(
      conn,
      :unprocessable_entity,
      "INVALID_HANDOVER_PIN",
      "That handover code is not right"
    )
  end

  def call(conn, {:error, :handover_locked}) do
    render_error(
      conn,
      :too_many_requests,
      "HANDOVER_LOCKED",
      "Too many wrong codes. Ask the requester for a new code"
    )
  end

  def call(conn, {:error, :over_budget}) do
    render_error(conn, :unprocessable_entity, "OVER_BUDGET", "That is over the budget cap")
  end

  def call(conn, {:error, :invalid_amount}) do
    render_error(conn, :unprocessable_entity, "VALIDATION_ERROR", "Enter the amount spent")
  end

  def call(conn, {:error, :invalid_reference}) do
    render_error(
      conn,
      :unprocessable_entity,
      "VALIDATION_ERROR",
      "The token or reference must be 80 characters or fewer"
    )
  end

  def call(conn, {:error, :invalid_queue}) do
    render_error(
      conn,
      :unprocessable_entity,
      "VALIDATION_ERROR",
      "People ahead must be a whole number from 0 to 1000"
    )
  end

  def call(conn, {:error, :invalid_repeat}) do
    render_error(
      conn,
      :unprocessable_entity,
      "VALIDATION_ERROR",
      "Repeat must be daily, weekly, biweekly, or monthly"
    )
  end

  def call(conn, {:error, :too_many_schedules}) do
    render_error(conn, :conflict, "CONFLICT", "You can have up to 20 repeating errands")
  end

  def call(conn, {:error, :not_open_yet}) do
    render_error(conn, :conflict, "NOT_OPEN_YET", "This errand is scheduled for later")
  end

  def call(conn, {:error, :price_changed}) do
    render_error(conn, :conflict, "PRICE_CHANGED", "The price changed. Check the new price")
  end

  def call(conn, {:error, :invalid_price}) do
    render_error(conn, :unprocessable_entity, "VALIDATION_ERROR", "Enter an amount in kwacha")
  end

  def call(conn, {:error, :not_negotiable}) do
    render_error(
      conn,
      :conflict,
      "NOT_NEGOTIABLE",
      "Counter offers are only for errands with the requester's own price"
    )
  end

  def call(conn, {:error, :invalid_counter}) do
    render_error(
      conn,
      :unprocessable_entity,
      "INVALID_COUNTER",
      "Counter with a price above the offer and within the allowed range"
    )
  end

  def call(conn, {:error, :too_many_offers}) do
    render_error(conn, :conflict, "CONFLICT", "This errand already has many counter offers")
  end

  def call(conn, {:error, :offer_gone}) do
    render_error(conn, :conflict, "OFFER_GONE", "That counter offer is no longer available")
  end

  def call(conn, {:error, :already_tipped}) do
    render_error(conn, :conflict, "ALREADY_TIPPED", "You already tipped for this errand")
  end

  def call(conn, {:error, :invalid_tip}) do
    render_error(conn, :unprocessable_entity, "INVALID_TIP", "That tip is too high")
  end

  def call(conn, {:error, :invalid_referral}) do
    render_error(
      conn,
      :unprocessable_entity,
      "INVALID_REFERRAL",
      "That referral code was not found"
    )
  end

  def call(conn, {:error, :referral_closed}) do
    render_error(
      conn,
      :conflict,
      "REFERRAL_CLOSED",
      "A referral code can only be added once, before your first finished errand"
    )
  end

  defp render_error(conn, status, code, message) do
    conn
    |> put_status(status)
    |> put_view(json: RunnersWeb.ErrorJSON)
    |> render(:error, code: code, message: message)
  end
end
