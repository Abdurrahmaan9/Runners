defmodule RunnersWeb.LandingLive do
  @moduledoc """
  Public landing page for the Runner launch in Lusaka.
  """

  use RunnersWeb, :live_view

  alias Runners.Waitlist
  alias Runners.Waitlist.Entry
  alias Runners.Waitlist.RateLimit

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Need it done? Get a Runner.")
     |> assign(:joined?, false)
     |> assign(:menu_open?, false)
     |> assign(:rate_limited?, false)
     |> assign(:client_ip, client_ip(socket))
     |> assign_form(Waitlist.change_entry(%Entry{}, %{"role" => "requester"}))}
  end

  @impl true
  def handle_event("validate", %{"entry" => params}, socket) do
    changeset =
      %Entry{}
      |> Waitlist.change_entry(hero_params(params))
      |> Map.put(:action, :validate)

    {:noreply, assign_form(socket, changeset)}
  end

  def handle_event("join", %{"entry" => params}, socket) do
    cond do
      RateLimit.check(socket.assigns.client_ip) == :error ->
        {:noreply, assign(socket, :rate_limited?, true)}

      honeypot_filled?(params) ->
        {:noreply, assign(socket, joined?: true, rate_limited?: false)}

      true ->
        case Waitlist.join(hero_params(params)) do
          {:ok, _entry} ->
            {:noreply, assign(socket, joined?: true, rate_limited?: false)}

          {:error, changeset} ->
            {:noreply,
             socket
             |> assign(:rate_limited?, false)
             |> assign_form(Map.put(changeset, :action, :insert))}
        end
    end
  end

  def handle_event("toggle_menu", _params, socket) do
    {:noreply, update(socket, :menu_open?, &(!&1))}
  end

  def handle_event("choose_runner", _params, socket) do
    socket = assign(socket, :menu_open?, false)

    if socket.assigns.joined? do
      {:noreply, socket}
    else
      changeset =
        Waitlist.change_entry(%Entry{}, %{
          "role" => "runner",
          "contact" => current_contact(socket)
        })

      {:noreply, assign_form(socket, changeset)}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.flash_group flash={@flash} />
    <div class="min-h-screen bg-mist text-ink">
      <nav class="site-nav" aria-label="Primary">
        <div class="mx-auto flex max-w-6xl items-center justify-between gap-4 px-5 py-3">
          <a href={~p"/"} class="inline-flex items-center" aria-label="Runner home">
            <img
              src={~p"/images/runner-lockup-for-dark-bg.svg"}
              alt="Runner"
              width="148"
              height="40"
              class="h-9 w-auto"
            />
          </a>

          <div class="hidden items-center gap-6 md:flex">
            <a href="#how-it-works" class="nav-link">How it works</a>
            <a href="#errands" class="nav-link">Errands</a>
            <a href="#safety" class="nav-link">Safety</a>
            <a href="#runners" class="nav-link">Become a runner</a>
            <a href="#waitlist" class="nav-cta">Join waitlist</a>
          </div>

          <button
            type="button"
            class="menu-toggle md:hidden"
            phx-click="toggle_menu"
            aria-expanded={to_string(@menu_open?)}
            aria-controls="mobile-menu"
          >
            {if @menu_open?, do: "Close", else: "Menu"}
          </button>
        </div>

        <div :if={@menu_open?} id="mobile-menu" class="mobile-menu md:hidden">
          <a href="#how-it-works" phx-click="toggle_menu">How it works</a>
          <a href="#errands" phx-click="toggle_menu">Errands</a>
          <a href="#safety" phx-click="toggle_menu">Safety</a>
          <a href="#runners" phx-click="toggle_menu">Become a runner</a>
          <a href="#waitlist" class="nav-cta" phx-click="toggle_menu">Join waitlist</a>
        </div>
      </nav>

      <section class="hero-wash text-white">
        <div class="mx-auto grid max-w-6xl items-center gap-12 px-5 py-12 lg:grid-cols-[1.05fr_0.95fr] lg:py-16">
          <div>
            <p class="text-sm font-semibold tracking-[0.18em] text-peach uppercase">
              Errands, run.
            </p>
            <h1 class="mt-4 max-w-xl text-4xl font-extrabold tracking-tight sm:text-5xl">
              Need it done? Get a <span class="text-peach">Runner.</span>
            </h1>
            <p class="mt-5 max-w-lg text-base leading-7 text-white/85">
              Post a pickup, a delivery, or a home chore. A nearby runner
              takes it and you can follow the trip to your door.
            </p>

            <div
              :if={@joined?}
              id="waitlist"
              class="mt-8 max-w-lg rounded-card bg-white px-5 py-6 text-ink shadow-soft"
              role="status"
            >
              <p class="text-lg font-extrabold">You're on the list.</p>
              <p class="mt-2 text-sm leading-6 text-ink/80">
                We'll be in touch before Runner launches in Lusaka.
              </p>
            </div>

            <.form
              :if={!@joined?}
              for={@form}
              id="waitlist-form"
              phx-change="validate"
              phx-submit="join"
              class="mt-8 max-w-lg rounded-card bg-white p-5 text-ink shadow-soft"
            >
              <div id="waitlist"></div>
              <input type="hidden" name="entry[source]" value="hero" />
              <div class="hp-field" aria-hidden="true">
                <label for="waitlist-company">Company</label>
                <input
                  type="text"
                  id="waitlist-company"
                  name="entry[company]"
                  value=""
                  tabindex="-1"
                  autocomplete="off"
                />
              </div>

              <fieldset>
                <legend class="sr-only">How do you want to join?</legend>
                <div class="grid grid-cols-2 gap-2 rounded-button bg-mist p-1">
                  <label class={[
                    "cursor-pointer rounded-[0.9rem] px-3 py-2.5 text-center text-sm font-semibold",
                    role_selected?(@form, "requester") && "bg-teal text-white",
                    !role_selected?(@form, "requester") && "text-ink"
                  ]}>
                    <input
                      type="radio"
                      name="entry[role]"
                      value="requester"
                      class="sr-only"
                      checked={role_selected?(@form, "requester")}
                    />
                    I need errands done
                  </label>
                  <label class={[
                    "cursor-pointer rounded-[0.9rem] px-3 py-2.5 text-center text-sm font-semibold",
                    role_selected?(@form, "runner") && "bg-amber text-white",
                    !role_selected?(@form, "runner") && "text-ink"
                  ]}>
                    <input
                      type="radio"
                      name="entry[role]"
                      value="runner"
                      class="sr-only"
                      checked={role_selected?(@form, "runner")}
                    />
                    I want to run
                  </label>
                </div>
              </fieldset>

              <div class="mt-4">
                <label for="waitlist-contact" class="text-sm font-semibold">
                  Phone or email
                </label>
                <div class="mt-2 flex overflow-hidden rounded-button border border-ink/10 bg-mist focus-within:border-teal">
                  <span
                    :if={!email_contact?(@form)}
                    class="flex items-center border-r border-ink/10 px-3 text-sm font-semibold text-teal"
                  >
                    +260
                  </span>
                  <input
                    type="text"
                    id="waitlist-contact"
                    name="entry[contact]"
                    value={contact_value(@form)}
                    autocomplete="email"
                    inputmode="email"
                    placeholder={contact_placeholder(@form)}
                    aria-invalid={contact_errors(@form) != []}
                    aria-describedby="waitlist-contact-error"
                    class="min-w-0 flex-1 bg-transparent px-3 py-3 text-base outline-none"
                  />
                </div>
                <p
                  :if={contact_errors(@form) != []}
                  id="waitlist-contact-error"
                  class="mt-2 text-sm font-semibold text-amber"
                >
                  {Enum.join(contact_errors(@form), " ")}
                </p>
              </div>

              <button
                type="submit"
                class="mt-4 w-full rounded-button bg-amber px-4 py-3 text-base font-extrabold text-white"
                phx-disable-with="Joining..."
              >
                Join the waitlist
              </button>
              <p
                :if={@rate_limited?}
                id="waitlist-rate-limit"
                class="mt-3 text-sm font-semibold text-amber"
                role="alert"
              >
                Too many attempts from this connection. Try again later.
              </p>
              <p class="mt-3 text-center text-sm text-ink/70">
                Launching first in Lusaka
              </p>
            </.form>
          </div>

          <div
            id="hero-media"
            data-video-slot="hero"
            class="flex justify-center lg:justify-end"
          >
            <div class="phone-float">
              <div class="phone-frame phone-frame-hero">
                <div class="phone-notch"></div>
                <div class="phone-screen">
                  <img
                    src={~p"/images/screens/live-tracking.webp"}
                    alt="Live tracking screen showing a runner on the way"
                    width="390"
                    height="844"
                  />
                </div>
              </div>
            </div>
          </div>
        </div>
      </section>

      <section id="showcase" class="showcase-wash text-white reveal" phx-hook="Reveal">
        <div class="mx-auto max-w-6xl px-5 py-16">
          <h2 class="max-w-3xl text-3xl font-extrabold tracking-tight uppercase sm:text-5xl">
            Bring every errand to your <span class="text-accent">doorstep</span>
          </h2>
          <div class="showcase-fan mt-12">
            <figure class="showcase-phone showcase-phone-left">
              <div class="phone-float">
              <div class="phone-frame">
                <div class="phone-notch"></div>
                <div class="phone-screen">
                  <img
                    src={~p"/images/screens/requester-home.webp"}
                    alt="Requester home with store pickup, delivery, and home chore"
                    width="390"
                    height="844"
                    loading="lazy"
                  />
                </div>
              </div>
              </div>
              <figcaption>Post an errand</figcaption>
            </figure>
            <figure class="showcase-phone showcase-phone-center">
              <div class="phone-float phone-float-delay-1">
              <div class="phone-frame">
                <div class="phone-notch"></div>
                <div class="phone-screen">
                  <div class="phone-map phone-map-showcase" aria-hidden="true">
                    <span class="phone-road phone-road-a"></span>
                    <span class="phone-road phone-road-b"></span>
                    <span class="phone-route"></span>
                    <span class="phone-pin phone-pin-start"></span>
                    <span class="phone-pin phone-pin-end"></span>
                    <span class="phone-runner phone-runner-move"></span>
                  </div>
                  <div class="phone-sheet">
                    <img
                      src={~p"/images/runner-mark-amber.svg"}
                      alt=""
                      width="28"
                      height="28"
                    />
                    <div>
                      <p class="phone-sheet-title">Runner on the way</p>
                      <p class="phone-sheet-copy">Live tracking to your door</p>
                    </div>
                  </div>
                </div>
              </div>
              </div>
              <figcaption>Track it live</figcaption>
            </figure>
            <figure class="showcase-phone showcase-phone-right">
              <div class="phone-float phone-float-delay-2">
              <div class="phone-frame">
                <div class="phone-notch"></div>
                <div class="phone-screen">
                  <img
                    src={~p"/images/screens/runner-alert.webp"}
                    alt="Runner alert for a nearby store pickup"
                    width="390"
                    height="844"
                    loading="lazy"
                  />
                </div>
              </div>
              </div>
              <figcaption>Runners get the alert</figcaption>
            </figure>
          </div>
        </div>
      </section>

      <section id="how-it-works" class="section-block reveal" phx-hook="Reveal">
        <div class="mx-auto max-w-6xl px-5 py-16">
          <h2 class="text-3xl font-extrabold tracking-tight">How it works</h2>
          <div class="mt-8 grid gap-4 md:grid-cols-3">
            <article class="info-card">
              <p class="step-index">1</p>
              <h3>Post the errand</h3>
              <p>Say what you need, where it starts, and where it should end.</p>
            </article>
            <article class="info-card">
              <p class="step-index">2</p>
              <h3>A nearby runner accepts</h3>
              <p>An available runner takes the job and heads out.</p>
            </article>
            <article class="info-card">
              <p class="step-index">3</p>
              <h3>Track it to your door</h3>
              <p>Follow the trip until the errand is handed over.</p>
            </article>
          </div>
        </div>
      </section>

      <section id="errands" class="section-block bg-white reveal" phx-hook="Reveal">
        <div class="mx-auto max-w-6xl px-5 py-16">
          <h2 class="text-3xl font-extrabold tracking-tight">What runners do</h2>
          <div class="mt-8 grid gap-4 sm:grid-cols-2">
            <article class="info-card">
              <h3>Queue-sitting</h3>
              <p>Hold a place in line when you cannot wait there yourself.</p>
            </article>
            <article class="info-card">
              <h3>Buy and deliver</h3>
              <p>Pick up what you need from a shop and bring it over.</p>
            </article>
            <article class="info-card">
              <h3>Pickups and parcels</h3>
              <p>Collect an order or move a parcel from one place to another.</p>
            </article>
            <article class="info-card">
              <h3>Home chores</h3>
              <p>Get a hand with a task at the house.</p>
            </article>
          </div>
        </div>
      </section>

      <section id="safety" class="section-block reveal" phx-hook="Reveal">
        <div class="mx-auto max-w-6xl px-5 py-16">
          <h2 class="text-3xl font-extrabold tracking-tight">Built on trust</h2>
          <div class="mt-8 grid gap-4 sm:grid-cols-2">
            <article class="info-card">
              <h3>Verified runners</h3>
              <p>Runners submit an NRC and a selfie before they can take jobs.</p>
            </article>
            <article class="info-card">
              <h3>Handover PIN</h3>
              <p>The dropoff uses a PIN so the errand reaches the right person.</p>
            </article>
            <article class="info-card">
              <h3>Photo proof</h3>
              <p>A photo can confirm the pickup or the handover.</p>
            </article>
            <article class="info-card">
              <h3>Live tracking</h3>
              <p>Watch the runner move from pickup to dropoff.</p>
            </article>
          </div>
        </div>
      </section>

      <section id="runners" class="runner-wash text-white reveal" phx-hook="Reveal">
        <div class="mx-auto flex max-w-6xl flex-col gap-6 px-5 py-16 md:flex-row md:items-end md:justify-between">
          <div class="max-w-xl">
            <h2 class="text-3xl font-extrabold tracking-tight">Run errands in Lusaka</h2>
            <p class="mt-4 text-base leading-7 text-white/90">
              Go online when you want to work. Nearby requests come to you,
              and you choose the ones you can take.
            </p>
          </div>
          <a
            href="#waitlist"
            class="inline-flex rounded-button bg-white px-5 py-3 text-base font-extrabold text-amber"
            phx-click="choose_runner"
          >
            Join as a runner
          </a>
        </div>
      </section>

      <section id="faq" class="section-block bg-white reveal" phx-hook="Reveal">
        <div class="mx-auto max-w-3xl px-5 py-16">
          <h2 class="text-3xl font-extrabold tracking-tight">FAQ</h2>
          <div class="mt-8 space-y-3">
            <details class="faq-item">
              <summary>When does Runner launch?</summary>
              <p>
                Runner is launching first in Lusaka. Join the waitlist and
                we will contact you before the app opens.
              </p>
            </details>
            <details class="faq-item">
              <summary>Will I pay in the app?</summary>
              <p>
                Payments are not part of the first release. The first launch
                covers posting, matching, and tracking errands.
              </p>
            </details>
            <details class="faq-item">
              <summary>Does it cost anything to join?</summary>
              <p>No. Joining the waitlist is free.</p>
            </details>
          </div>
        </div>
      </section>

      <footer class="border-t border-ink/10 bg-mist">
        <div class="mx-auto flex max-w-6xl flex-col gap-4 px-5 py-8 sm:flex-row sm:items-center sm:justify-between">
          <img
            src={~p"/images/runner-lockup-for-light-bg.svg"}
            alt="Runner"
            width="148"
            height="40"
            class="h-9 w-auto"
          />
          <p class="text-sm text-ink/70">© 2026 Runner · Lusaka, Zambia</p>
        </div>
      </footer>
    </div>
    """
  end

  defp assign_form(socket, changeset) do
    assign(socket, :form, to_form(changeset, as: :entry))
  end

  defp hero_params(params) do
    params
    |> Map.drop(["company"])
    |> Map.put("source", "hero")
    |> Map.update("role", "requester", &normalize_role/1)
  end

  defp honeypot_filled?(params) do
    company =
      params
      |> Map.get("company", "")
      |> to_string()
      |> String.trim()

    company != ""
  end

  defp client_ip(socket) do
    headers = get_connect_info(socket, :x_headers) || []

    case List.keyfind(headers, "x-forwarded-for", 0) do
      {_header, forwarded} ->
        forwarded
        |> String.split(",")
        |> List.first()
        |> String.trim()

      nil ->
        peer_ip(socket)
    end
  end

  defp peer_ip(socket) do
    case get_connect_info(socket, :peer_data) do
      %{address: address} ->
        address |> :inet.ntoa() |> to_string()

      _missing ->
        "unknown"
    end
  end

  defp normalize_role(role) when role in ["requester", "runner"], do: role
  defp normalize_role(_role), do: "requester"

  defp current_contact(socket) do
    case socket.assigns.form[:contact].value do
      value when is_binary(value) -> value
      _other -> ""
    end
  end

  defp role_selected?(form, role) do
    to_string(form[:role].value || "requester") == role
  end

  defp email_contact?(form) do
    form
    |> contact_value()
    |> String.contains?("@")
  end

  defp contact_value(form) do
    case form[:contact].value do
      value when is_binary(value) -> display_contact(value)
      _other -> ""
    end
  end

  defp display_contact("+260" <> rest), do: rest
  defp display_contact(value), do: value

  defp contact_placeholder(form) do
    if email_contact?(form), do: "you@email.com", else: "971 234 567"
  end

  defp contact_errors(form) do
    field = form[:contact]

    if field.errors != [] and (form.source.action || used_input?(field)) do
      Enum.map(field.errors, &translate_error/1)
    else
      []
    end
  end

  defp translate_error({message, opts}) do
    Enum.reduce(opts, message, fn {key, value}, acc ->
      String.replace(acc, "%{#{key}}", to_string(value))
    end)
  end
end
