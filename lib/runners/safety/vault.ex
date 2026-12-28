defmodule Runners.Safety.Vault do
  @moduledoc """
  AES-256-GCM encryption for identity documents stored in the database.

  The key comes from `IDENTITY_ENCRYPTION_KEY`, falling back to the endpoint
  `secret_key_base`. Changing the key makes stored documents unreadable.
  """

  @aad "runners.identity.v1"

  def encrypt(plaintext) when is_binary(plaintext) do
    iv = :crypto.strong_rand_bytes(12)

    {ciphertext, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, key(), iv, plaintext, @aad, true)

    <<1, iv::binary, tag::binary, ciphertext::binary>>
  end

  def decrypt(<<1, iv::binary-size(12), tag::binary-size(16), ciphertext::binary>>) do
    case :crypto.crypto_one_time_aead(:aes_256_gcm, key(), iv, ciphertext, @aad, tag, false) do
      :error -> {:error, :not_found}
      plaintext -> {:ok, plaintext}
    end
  end

  def decrypt(_other), do: {:error, :not_found}

  defp key do
    secret =
      Application.get_env(:runners, :identity_encryption_key) ||
        Application.fetch_env!(:runners, RunnersWeb.Endpoint)[:secret_key_base]

    :crypto.mac(:hmac, :sha256, secret, @aad)
  end
end
