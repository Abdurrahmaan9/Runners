defmodule Runners.WaitlistTest do
  use Runners.DataCase, async: true

  alias Runners.Waitlist
  alias Runners.Waitlist.Entry

  test "join stores a local phone number in +260 form" do
    assert {:ok, entry} =
             Waitlist.join(%{
               "contact" => "0971 234 567",
               "role" => "requester",
               "source" => "hero"
             })

    assert entry.contact == "+260971234567"
    assert entry.contact_type == :phone
    assert entry.role == :requester
    assert entry.source == "hero"
  end

  test "join lowercases an email address" do
    assert {:ok, entry} =
             Waitlist.join(%{
               contact: "  Amina@Example.COM ",
               role: :runner
             })

    assert entry.contact == "amina@example.com"
    assert entry.contact_type == :email
    assert entry.role == :runner
    assert entry.source == nil
  end

  test "join rejects an invalid phone number and an invalid email" do
    assert {:error, phone_changeset} =
             Waitlist.join(%{"contact" => "12345", "role" => "requester"})

    assert "must be a Zambian number, for example 971234567" in errors_on(phone_changeset).contact

    assert {:error, email_changeset} =
             Waitlist.join(%{"contact" => "not-an-email@", "role" => "runner"})

    assert "must be a valid email" in errors_on(email_changeset).contact
  end

  test "join rejects a contact that is already on the waitlist" do
    assert {:ok, _entry} =
             Waitlist.join(%{"contact" => "971234567", "role" => "requester"})

    assert {:error, changeset} =
             Waitlist.join(%{"contact" => "+260 97 123 4567", "role" => "runner"})

    assert "is already on the waitlist" in errors_on(changeset).contact

    assert {:ok, _email} =
             Waitlist.join(%{"contact" => "amina@example.com", "role" => "requester"})

    assert {:error, email_changeset} =
             Waitlist.join(%{"contact" => "AMINA@EXAMPLE.COM", "role" => "runner"})

    assert "is already on the waitlist" in errors_on(email_changeset).contact
  end

  test "join rejects a missing contact or an unknown role" do
    assert {:error, missing} = Waitlist.join(%{"role" => "requester"})
    assert "can't be blank" in errors_on(missing).contact

    assert {:error, role} =
             Waitlist.join(%{"contact" => "971234567", "role" => "admin"})

    assert "is invalid" in errors_on(role).role
  end

  test "count and list_entries return newest entries first" do
    assert Waitlist.count() == 0

    {:ok, first} = Waitlist.join(%{"contact" => "971000101", "role" => "requester"})
    {:ok, second} = Waitlist.join(%{"contact" => "runner@example.com", "role" => "runner"})

    assert Waitlist.count() == 2
    assert Enum.map(Waitlist.list_entries(), & &1.id) == [second.id, first.id]
    assert Enum.map(Waitlist.list_entries(role: :runner), & &1.id) == [second.id]
    assert Enum.map(Waitlist.list_entries(contact_type: :phone), & &1.id) == [first.id]
    assert length(Waitlist.list_entries(limit: 1)) == 1
  end

  test "change_entry flags a contact that is already on the waitlist" do
    assert {:ok, _entry} =
             Waitlist.join(%{"contact" => "971000202", "role" => "requester"})

    changeset =
      Waitlist.change_entry(%Entry{}, %{
        "contact" => "0971000202",
        "role" => "runner"
      })

    refute changeset.valid?
    assert "is already on the waitlist" in errors_on(changeset).contact
  end

  test "to_csv exports newest entries first" do
    {:ok, _first} =
      Waitlist.join(%{"contact" => "971000303", "role" => "requester", "source" => "hero"})

    {:ok, _second} =
      Waitlist.join(%{"contact" => "amina@example.com", "role" => "runner"})

    csv = Waitlist.to_csv()

    assert csv =~ "contact,contact_type,role,source,inserted_at\n"
    assert csv =~ "amina@example.com,email,runner,,"
    assert csv =~ "+260971000303,phone,requester,hero,"

    [_header, first_row | _rest] = String.split(csv, "\n", trim: true)
    assert String.starts_with?(first_row, "amina@example.com,")
  end
end
