defmodule Runners.Accounts.AdminSeed do
  @moduledoc """
  Creates the platform admin from configuration when the server starts.

  Production reads `ADMIN_PHONE`, `ADMIN_PASSWORD`, and the optional
  `ADMIN_NAME`. An existing admin with that phone gets the configured
  password. A requester or runner account is never turned into an admin.
  """

  require Logger

  alias Runners.Accounts
  alias Runners.Accounts.User
  alias Runners.Repo

  @min_password 12

  @doc "Runs once at boot. A failure is logged and does not stop the server."
  def run(config) do
    case ensure(config) do
      {:ok, result} ->
        Logger.info("admin seed: #{result}")

      {:error, reason} ->
        Logger.error("admin seed skipped: #{reason}")
    end
  rescue
    exception -> Logger.error("admin seed failed: #{inspect(exception.__struct__)}")
  end

  def ensure(config) do
    phone = present(config[:phone])
    password = present(config[:password])
    name = present(config[:name]) || "Platform Admin"

    cond do
      is_nil(phone) or is_nil(password) ->
        {:error, "ADMIN_PHONE and ADMIN_PASSWORD are both required"}

      String.length(password) < @min_password ->
        {:error, "ADMIN_PASSWORD must be at least #{@min_password} characters"}

      true ->
        case Accounts.get_user_by_phone(phone) do
          nil -> create(phone, password, name)
          %User{role: :admin} = admin -> sync(admin, password)
          %User{} -> {:error, "ADMIN_PHONE belongs to an account that is not an admin"}
        end
    end
  end

  defp create(phone, password, name) do
    %{phone_number: phone, password: password, full_name: name, role: "admin"}
    |> Accounts.register_user(allow_admin: true)
    |> result(:created)
  end

  defp sync(admin, password) do
    if Bcrypt.verify_pass(password, admin.password_hash) do
      {:ok, :unchanged}
    else
      admin
      |> User.changeset(%{password: password})
      |> Repo.update()
      |> result(:password_updated)
    end
  end

  defp result({:ok, _user}, outcome), do: {:ok, outcome}

  defp result({:error, %Ecto.Changeset{errors: errors}}, _outcome) do
    fields = errors |> Keyword.keys() |> Enum.uniq() |> Enum.join(", ")
    {:error, "invalid #{fields}"}
  end

  defp result({:error, _reason}, _outcome), do: {:error, "could not save the admin"}

  defp present(value) when is_binary(value) do
    if String.trim(value) == "", do: nil, else: value
  end

  defp present(_value), do: nil
end
