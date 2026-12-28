defmodule Runners.Messaging do
  @moduledoc """
  Sends SMS and WhatsApp messages through a configured provider.

  SMS goes through Africa's Talking when `AT_API_KEY` is set, otherwise
  Twilio. WhatsApp goes through Twilio.
  """

  @callback send_message(channel :: :sms | :whatsapp, to :: String.t(), body :: String.t()) ::
              :ok | {:error, term()}

  def configured?(channel) do
    case adapter() do
      Runners.Messaging.Providers -> Runners.Messaging.Providers.configured?(channel)
      nil -> false
      _other -> true
    end
  end

  def send_message(channel, to, body) do
    case adapter() do
      nil -> {:error, :not_configured}
      adapter -> adapter.send_message(channel, to, body)
    end
  end

  defp adapter, do: Application.get_env(:runners, :messaging_adapter, Runners.Messaging.Providers)
end
