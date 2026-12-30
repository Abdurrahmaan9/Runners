defmodule RunnersWeb.Plugs.WaitlistAdminAuth do
  @moduledoc """
  Protects the waitlist admin pages with HTTP basic auth.
  """

  def init(opts), do: opts

  def call(conn, _opts) do
    credentials = Application.fetch_env!(:runners, :waitlist_admin)

    Plug.BasicAuth.basic_auth(conn,
      username: Keyword.fetch!(credentials, :username),
      password: Keyword.fetch!(credentials, :password)
    )
  end
end
