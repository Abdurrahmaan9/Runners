defmodule RunnersWeb.ContactJSON do
  @moduledoc false

  alias Runners.Tasks.Message

  def message(%Message{} = message) do
    %{
      id: message.id,
      task_id: message.task_id,
      sender_id: message.sender_id,
      body: message.body,
      inserted_at: message.inserted_at
    }
  end
end
