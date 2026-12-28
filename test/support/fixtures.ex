defmodule Runners.Fixtures do
  @moduledoc """
  Test data builders for accounts and tasks.
  """

  alias Runners.Accounts
  alias Runners.Tasks

  def unique_phone do
    suffix =
      System.unique_integer([:positive, :monotonic])
      |> Integer.to_string()
      |> String.pad_leading(8, "0")
      |> String.slice(-8, 8)

    "+2609" <> suffix
  end

  def register_user!(attrs \\ %{}) do
    role = to_string(attrs[:role] || attrs["role"] || "requester")

    params = %{
      "phone_number" => attrs[:phone_number] || attrs["phone_number"] || unique_phone(),
      "password" => attrs[:password] || attrs["password"] || "password123",
      "full_name" => attrs[:full_name] || attrs["full_name"] || "Test User",
      "role" => role
    }

    opts = if role == "admin", do: [allow_admin: true], else: []
    {:ok, user} = Accounts.register_user(params, opts)

    if role == "runner" and Map.get(attrs, :verified, true) do
      user |> Ecto.Changeset.change(is_verified: true) |> Runners.Repo.update!()
    else
      user
    end
  end

  def proof_photo, do: Base.encode64(<<0xFF, 0xD8, 0xFF, 0xE0, "jpeg-bytes">>)

  @doc "Adds the proofs a step needs and advances the task."
  def advance!(task, runner, "in_progress") do
    {:ok, task} = Tasks.put_proof(task, runner, "proof_pickup", %{"data" => proof_photo()})

    task =
      if task.task_type == :store_pickup do
        {:ok, task} = Tasks.put_proof(task, runner, "proof_receipt", %{"data" => proof_photo()})
        task
      else
        task
      end

    {:ok, task} = Tasks.advance_task(task, runner, "in_progress")
    task
  end

  def advance!(task, runner, "completed") do
    {:ok, task} = Tasks.put_proof(task, runner, "proof_dropoff", %{"data" => proof_photo()})
    {:ok, task} = Tasks.advance_task(task, runner, "completed", task.handover_pin)
    task
  end

  def task_attrs(overrides \\ %{}) do
    Map.merge(
      %{
        "title" => "Pick up groceries",
        "description" => "Buy milk and bread from the shop.",
        "task_type" => "store_pickup",
        "pickup_address" => "Shoprite Cairo Road, Lusaka",
        "pickup_location" => %{"lat" => -15.4167, "lng" => 28.2833},
        "dropoff_address" => "Kabulonga, Lusaka",
        "dropoff_location" => %{"lat" => -15.43, "lng" => 28.35},
        "estimated_cost" => "75.00"
      },
      overrides
    )
  end

  def create_task!(requester, overrides \\ %{}) do
    {:ok, task} = Tasks.create_task(requester, task_attrs(overrides))
    task
  end
end
