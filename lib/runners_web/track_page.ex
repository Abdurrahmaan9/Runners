defmodule RunnersWeb.TrackPage do
  @moduledoc "The public live tracking page opened from a shared trip link."

  @external_resource Path.join(__DIR__, "track_page.html")
  @html File.read!(@external_resource)

  def render(nonce), do: String.replace(@html, "__NONCE__", nonce)
end
