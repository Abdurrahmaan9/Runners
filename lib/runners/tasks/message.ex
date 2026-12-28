defmodule Runners.Tasks.Message do
  @moduledoc """
  An in-app chat message between a task's requester and runner.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias Runners.Accounts.User
  alias Runners.Tasks.Task

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "task_messages" do
    field :body, :string

    belongs_to :task, Task
    belongs_to :sender, User

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  def changeset(message, attrs) do
    message
    |> cast(attrs, [:body])
    |> update_change(:body, &String.trim/1)
    |> validate_required([:body])
    |> validate_length(:body, max: 1_000)
  end
end
