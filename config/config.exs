# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :runners,
  ecto_repos: [Runners.Repo],
  generators: [timestamp_type: :utc_datetime, binary_id: true],
  redis_url: "redis://localhost:6379/0",
  dispatch_radius_meters: 5_000,
  location_sync_interval_seconds: 30,
  cors_origins: :any,
  waitlist_rate_limit: [limit: 8, window_ms: 600_000],
  waitlist_admin: [username: "waitlist", password: "waitlist-dev"]

config :runners, Runners.Auth.Guardian,
  issuer: "runners",
  secret_key: "dev-only-change-before-any-real-deployment-runners-phase-1",
  ttl: {7, :days}

# Configure the endpoint
config :runners, RunnersWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: RunnersWeb.ErrorHTML, json: RunnersWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Runners.PubSub,
  live_view: [signing_salt: "sDQrqgAT"]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

config :phoenix, :filter_parameters, [
  "password",
  "token",
  "dropoff_photo",
  "voice_note",
  "data",
  "handover_pin",
  "nrc_",
  "selfie",
  "recipient_phone",
  "topup_account",
  "topup_reference",
  "contact"
]

config :esbuild,
  version: "0.25.5",
  default: [
    args:
      ~w(js/app.js --bundle --target=es2017 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/*),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Path.expand("../deps", __DIR__)}
  ]

config :tailwind,
  version: "4.3.0",
  default: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__)
  ]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
