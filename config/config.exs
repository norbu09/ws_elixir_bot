import Config

config :ws_elixir_bot,
  host: System.get_env("WS_HOST", "https://wikistocks.pires.gg/"),
  trading: [
    high_confidence_threshold: 0.7,
    moderate_confidence_threshold: 0.4,
    max_position_size: 0.2,
    min_position_size: 0.05,
    stop_loss_pct: 0.05,
    take_profit_pct: 0.15,
    polymarket_window_hours: 24,
    wikipedia_window_hours: 48
  ],
  polymarket: [
    watched_tags: ["science", "politics", "crypto", "sports"],
    min_volume: 10000,
    max_markets: 50,
    cache_ttl: 30000
  ]
