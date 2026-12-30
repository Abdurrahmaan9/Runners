defmodule Runners.Accounts.AdminSeedTest do
  use Runners.DataCase, async: true

  import Runners.Fixtures

  alias Runners.Accounts
  alias Runners.Accounts.AdminSeed

  @config [phone: "971000009", password: "a-long-admin-secret", name: "Ops Admin"]

  test "creates an admin who can sign in, and is safe to rerun" do
    assert {:ok, :created} = AdminSeed.ensure(@config)
    assert {:ok, :unchanged} = AdminSeed.ensure(@config)

    assert {:ok, %{role: :admin, full_name: "Ops Admin"}} =
             Accounts.authenticate_by_phone_and_password("971000009", "a-long-admin-secret")
  end

  test "updates the password of an existing admin" do
    {:ok, :created} = AdminSeed.ensure(@config)

    assert {:ok, :password_updated} =
             AdminSeed.ensure(Keyword.put(@config, :password, "another-long-secret"))

    assert {:ok, _admin} =
             Accounts.authenticate_by_phone_and_password("971000009", "another-long-secret")
  end

  test "never promotes an existing requester or runner" do
    register_user!(%{phone_number: "971000009", role: "runner"})

    assert {:error, _reason} = AdminSeed.ensure(@config)
    assert %{role: :runner} = Accounts.get_user_by_phone("971000009")
  end

  test "rejects missing or weak settings" do
    assert {:error, _reason} = AdminSeed.ensure(phone: "971000009")
    assert {:error, _reason} = AdminSeed.ensure(Keyword.put(@config, :password, "short"))
    assert {:error, "invalid phone_number"} = AdminSeed.ensure(Keyword.put(@config, :phone, "x"))
    assert Accounts.get_user_by_phone("971000009") == nil
  end
end
