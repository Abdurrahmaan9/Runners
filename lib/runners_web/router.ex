defmodule RunnersWeb.Router do
  use RunnersWeb, :router

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :auth do
    plug RunnersWeb.AuthPipeline
  end

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {RunnersWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug RunnersWeb.Plugs.WaitlistRateLimit
  end

  pipeline :waitlist_admin do
    plug :accepts, ["html", "csv"]
    plug :fetch_session
    plug :put_root_layout, html: {RunnersWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug RunnersWeb.Plugs.WaitlistAdminAuth
  end

  scope "/api", RunnersWeb do
    pipe_through :api

    get "/health", HealthController, :show
    post "/auth/register", AuthController, :register
    post "/auth/login", AuthController, :login
    get "/share/:token", SafetyController, :shared
  end

  scope "/", RunnersWeb do
    pipe_through :browser

    live "/", LandingLive
  end

  scope "/admin", RunnersWeb do
    pipe_through :waitlist_admin

    get "/waitlist", WaitlistAdminController, :index
    get "/waitlist.csv", WaitlistAdminController, :export
  end

  scope "/", RunnersWeb do
    get "/track/:token", SafetyController, :track_page
  end

  scope "/api", RunnersWeb do
    pipe_through [:api, :auth]

    get "/auth/me", AuthController, :me
    get "/admin/stats", AdminController, :stats
    get "/admin/heatmap", AdminController, :heatmap
    get "/admin/errands", AdminController, :errands
    get "/admin/audit", AdminController, :audit
    get "/admin/waitlist", AdminController, :waitlist
    get "/admin/people", AdminController, :people
    post "/admin/people", AdminController, :create_person
    get "/admin/people/:id", AdminController, :show_person
    get "/admin/people/:id/errands", AdminController, :person_errands
    patch "/admin/people/:id", AdminController, :update_person
    post "/admin/people/:id/block", AdminController, :block_person
    post "/admin/people/:id/unblock", AdminController, :unblock_person
    get "/admin/verifications", SafetyController, :verifications
    get "/admin/verifications/:id", SafetyController, :verification
    get "/admin/verifications/:id/documents/:kind", SafetyController, :document
    post "/admin/verifications/:id/review", SafetyController, :review
    get "/admin/sos", SafetyController, :alerts
    post "/admin/sos/:id/resolve", SafetyController, :resolve

    get "/runners/me/verification", SafetyController, :my_verification
    post "/runners/me/verification", SafetyController, :submit_verification
    post "/runners/me/sos", SafetyController, :sos

    patch "/runners/me/status", RunnerController, :update_status
    post "/runners/me/location", RunnerController, :update_location
    post "/runners/me/locations", RunnerController, :update_locations
    get "/runners/nearby", RunnerController, :nearby
    get "/runners/me/earnings", GrowthController, :earnings
    get "/runners/me/busy-areas", GrowthController, :busy_areas
    patch "/runners/me/community", GrowthController, :community

    get "/me/business", GrowthController, :business
    patch "/me/business", GrowthController, :set_business
    delete "/me/business", GrowthController, :clear_business
    get "/me/referrals", GrowthController, :referrals
    post "/me/referrals", GrowthController, :redeem

    post "/pricing/quote", TaskController, :price_quote
    resources "/tasks", TaskController, except: [:new, :edit]
    post "/tasks/:id/accept", TaskController, :accept
    post "/tasks/:id/offers", TaskController, :counter
    post "/tasks/:id/offers/:offer_id/accept", TaskController, :accept_offer
    delete "/tasks/:id/offers/:offer_id", TaskController, :drop_offer
    post "/tasks/:id/tip", TaskController, :tip
    post "/tasks/:id/status", TaskController, :update_status
    post "/tasks/:id/cancel", TaskController, :cancel
    get "/tasks/:id/media/:kind", TaskController, :media
    post "/tasks/:id/proofs/:kind", TaskController, :proof
    post "/tasks/:id/queue", TaskController, :queue
    get "/schedules", ScheduleController, :index
    patch "/schedules/:id", ScheduleController, :update
    delete "/schedules/:id", ScheduleController, :delete
    get "/tasks/:id/handover", TaskController, :handover
    post "/tasks/:id/handover/reset", TaskController, :reset_handover
    get "/tasks/:id/recipient", TaskController, :recipient
    patch "/tasks/:id/recipient", TaskController, :update_recipient
    post "/tasks/:id/share", SafetyController, :share
    delete "/tasks/:id/share", SafetyController, :stop_sharing
    get "/tasks/:id/contact", ContactController, :show
    get "/tasks/:id/messages", ContactController, :index
    post "/tasks/:id/messages", ContactController, :create
  end
end
