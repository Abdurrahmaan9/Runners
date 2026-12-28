alias Runners.Accounts

public_users = [
  %{
    phone_number: "971000001",
    password: "password123",
    full_name: "Amina Banda",
    role: "requester"
  },
  %{
    phone_number: "971000002",
    password: "password123",
    full_name: "Joseph Phiri",
    role: "runner"
  }
]

for attrs <- public_users do
  if is_nil(Accounts.get_user_by_phone(attrs.phone_number)) do
    {:ok, _user} = Accounts.register_user(attrs)
  end
end

"971000002"
|> Accounts.get_user_by_phone()
|> Ecto.Changeset.change(is_verified: true)
|> Runners.Repo.update!()

admin = %{
  phone_number: "971000003",
  password: "password123",
  full_name: "Platform Admin",
  role: "admin"
}

if is_nil(Accounts.get_user_by_phone(admin.phone_number)) do
  {:ok, _admin} = Accounts.register_user(admin, allow_admin: true)
end
