defmodule Runners.Messaging.Providers do
  @moduledoc false

  @behaviour Runners.Messaging

  def configured?(channel), do: provider(channel) != nil

  @impl true
  def send_message(channel, to, body) do
    case provider(channel) do
      nil -> {:error, :not_configured}
      {:africas_talking, config} -> africas_talking(config, to, body)
      {:twilio, config} -> twilio(config, channel, to, body)
    end
  end

  defp provider(:sms) do
    config = config()

    cond do
      present?(config[:at_api_key]) and present?(config[:at_username]) ->
        {:africas_talking, config}

      twilio?(config) and present?(config[:twilio_sms_from]) ->
        {:twilio, config}

      true ->
        nil
    end
  end

  defp provider(:whatsapp) do
    config = config()

    if twilio?(config) and present?(config[:twilio_whatsapp_from]),
      do: {:twilio, config},
      else: nil
  end

  defp twilio?(config),
    do: present?(config[:twilio_account_sid]) and present?(config[:twilio_auth_token])

  defp africas_talking(config, to, body) do
    host =
      if config[:at_username] == "sandbox",
        do: "api.sandbox.africastalking.com",
        else: "api.africastalking.com"

    form =
      %{"username" => config[:at_username], "to" => to, "message" => body}
      |> then(fn form ->
        if present?(config[:at_sender_id]),
          do: Map.put(form, "from", config[:at_sender_id]),
          else: form
      end)

    headers = [
      {~c"apiKey", String.to_charlist(config[:at_api_key])},
      {~c"accept", ~c"application/json"}
    ]

    with {:ok, response} <- post("https://#{host}/version1/messaging", headers, form) do
      case Jason.decode(response) do
        {:ok, %{"SMSMessageData" => %{"Recipients" => [%{"statusCode" => code} | _]}}}
        when code in [100, 101, 102] ->
          :ok

        _ ->
          {:error, :rejected}
      end
    end
  end

  defp twilio(config, channel, to, body) do
    sid = config[:twilio_account_sid]
    auth = Base.encode64("#{sid}:#{config[:twilio_auth_token]}")

    {from, to} =
      case channel do
        :whatsapp ->
          {"whatsapp:" <> String.replace_prefix(config[:twilio_whatsapp_from], "whatsapp:", ""),
           "whatsapp:" <> to}

        :sms ->
          {config[:twilio_sms_from], to}
      end

    url = "https://api.twilio.com/2010-04-01/Accounts/#{sid}/Messages.json"
    headers = [{~c"authorization", String.to_charlist("Basic " <> auth)}]

    with {:ok, _response} <- post(url, headers, %{"From" => from, "To" => to, "Body" => body}) do
      :ok
    end
  end

  defp post(url, headers, form) do
    request =
      {String.to_charlist(url), headers, ~c"application/x-www-form-urlencoded",
       URI.encode_query(form)}

    ssl = [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]

    case :httpc.request(:post, request, [timeout: 10_000, connect_timeout: 5_000, ssl: ssl],
           body_format: :binary
         ) do
      {:ok, {{_, status, _}, _headers, response}} when status in 200..299 -> {:ok, response}
      {:ok, {{_, status, _}, _headers, _response}} -> {:error, {:http, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  defp config, do: Application.get_env(:runners, :messaging, [])

  defp present?(value), do: is_binary(value) and value != ""
end
