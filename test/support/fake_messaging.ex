defmodule Runners.FakeMessaging do
  @moduledoc "Records messages in the calling test process."

  @behaviour Runners.Messaging

  @impl true
  def send_message(channel, to, body) do
    send(self(), {:message, channel, to, body})
    Process.get(:fake_messaging_result, :ok)
  end
end
