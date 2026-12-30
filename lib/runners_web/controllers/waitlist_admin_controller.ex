defmodule RunnersWeb.WaitlistAdminController do
  use RunnersWeb, :controller

  alias Runners.Waitlist

  def index(conn, _params) do
    conn
    |> assign(:page_title, "Waitlist")
    |> assign(:noindex, true)
    |> render(:index,
      entries: Waitlist.list_entries(),
      count: Waitlist.count()
    )
  end

  def export(conn, _params) do
    conn
    |> put_resp_content_type("text/csv")
    |> put_resp_header(
      "content-disposition",
      "attachment; filename=\"waitlist.csv\""
    )
    |> send_resp(200, Waitlist.to_csv())
  end
end
