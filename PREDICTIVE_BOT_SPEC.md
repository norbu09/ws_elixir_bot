# Wikistocks Predictive Trading Bot - Specification

## Overview

A trading bot that uses **Polymarket** prediction market data and **Wikipedia pageview analytics** to predict Wikistocks price movements and execute trades.

## Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                    Predictive Trading Bot                        │
├─────────────────────────────────────────────────────────────────┤
│                                                                  │
│  ┌─────────────┐    ┌──────────────┐    ┌─────────────────┐   │
│  │ Polymarket  │    │   Wikipedia  │    │    Wikistocks   │   │
│  │   Client    │    │   Client     │    │   API Client    │   │
│  └──────┬──────┘    └──────┬───────┘    └────────┬────────┘   │
│         │                   │                     │             │
│         └─────────┬─────────┘                     │             │
│                   │                               │             │
│                   ▼                               ▼             │
│         ┌─────────────────┐           ┌─────────────────┐      │
│         │   Sentiment     │           │     Trading     │      │
│         │    Analyzer     │──────────▶│     Engine      │      │
│         └─────────────────┘           └─────────────────┘      │
│                                                   │             │
└───────────────────────────────────────────────────┼─────────────┘
                                                    │
                                                    ▼
                                          ┌─────────────────┐
                                          │  Trade Executor │
                                          └─────────────────┘
```

## Data Sources

### 1. Polymarket Gamma API (Free, No Auth)
- **Base URL**: `https://gamma-api.polymarket.com`
- **Endpoints**:
  - `GET /markets` - List markets with filters
  - `GET /markets/{id}` - Market details
  - `GET /events` - List events
- **Key Data**:
  - `volumeNum` - Trading volume
  - `outcomePrices` - Implied probabilities
  - `oneHourPriceChange` / `oneDayPriceChange` - Trend indicators
  - `bestBid` / `bestAsk` - Order book spread

### 2. Wikipedia Analytics API (Free, No Auth)
- **Base URL**: `https://wikimedia.org/api/rest_v1/metrics/`
- **Endpoints**:
  - `GET /pageviews/per-article/{project}/{access}/{agent}/{page}/daily/{start}/{end}`
  - `GET /pageviews/aggregate/{project}/{access}/{agent}/{granularity}/{start}/{end}`
- **Key Data**:
  - `views` - Page view counts
  - `timestamp` - Time series data

### 3. Wikistocks API (Existing)
- **Base URL**: Configurable via `WS_HOST`
- **Auth**: CSRF + Bearer token
- **Endpoints**: See `api_docs.txt`

## Modules

### `WsElixirBot.ExternalApiClients.PolymarketClient`
```elixir
defmodule WsElixirBot.ExternalApiClients.PolymarketClient do
  @base_url "https://gamma-api.polymarket.com"

  def list_markets(opts \\ [])
  def get_market(market_id)
  def get_event(event_id)
  def get_price_history(token_id, days \\ 30)
end
```

### `WsElixirBot.ExternalApiClients.WikipediaClient`
```elixir
defmodule WsElixirBot.ExternalApiClients.WikipediaClient do
  @base_url "https://wikimedia.org/api/rest_v1/metrics"

  def get_page_views(page, project \\ "en.wikipedia.org", days \\ 7)
  def get_daily_views(page, start_date, end_date)
  def search_correlated_topics(keyword)
end
```

### `WsElixirBot.SentimentAnalyzer`
```elixir
defmodule WsElixirBot.SentimentAnalyzer do
  @type sentiment_score :: float()  # -1.0 to 1.0
  @type market_data :: %{
    question: String.t(),
    volume: number(),
    price_change_1h: float(),
    price_change_24h: float(),
    outcomes: [String.t()]
  }

  def calculate_polymarket_sentiment(market_data) :: sentiment_score()
  def calculate_wikipedia_velocity(page_views) :: float()
  def detect_trend_direction(polymarket_sentiment, wikipedia_velocity) :: :bullish | :bearish | :neutral
end
```

### `WsElixirBot.TradingEngine`
```elixir
defmodule WsElixirBot.TradingEngine do
  def decide_trade(sentiment, price_data, portfolio_state) :: :buy | :sell | :hold
  def calculate_position_size(balance, confidence, risk_tolerance)
  def should_take_profit(current_price, entry_price, target_percentage)
  def should_stop_loss(current_price, entry_price, max_loss_percentage)
end
```

## Strategy: Correlation-Based Trading

### Hypothesis
Prediction market volume + price movement on a topic → Wikipedia page traffic on related articles → Wikistocks price movement.

### Indicators

1. **Polymarket Sentiment Score**
   - Combine probability changes, volume surges, and price momentum
   - Score range: -1.0 (bearish) to +1.0 (bullish)

2. **Wikipedia Traffic Velocity**
   - % change in page views over last 24h vs 7-day average
   - Sudden spikes indicate breaking news/interest

3. **Cross-Signal Confirmation**
   - Both Polymarket and Wikipedia trending same direction → High confidence
   - Divergence → Lower confidence or no trade

### Trade Decision Matrix

| Polymarket | Wikipedia | Action |
|------------|-----------|--------|
| Bullish    | Bullish   | BUY (high conviction) |
| Bullish    | Neutral   | BUY (moderate) |
| Bearish    | Bearish   | SELL (high conviction) |
| Bearish    | Neutral   | SELL (moderate) |
| Neutral    | Any       | HOLD |
| Diverged   | Diverged  | HOLD |

## Configuration

```elixir
config :ws_elixir_bot,
  host: "https://wikistocks.pires.gg/",
  
  trading: [
    # Confidence thresholds
    high_confidence_threshold: 0.7,
    moderate_confidence_threshold: 0.4,
    
    # Position sizing
    max_position_size: 0.2,  # 20% of balance
    min_position_size: 0.05, # 5% of balance
    
    # Risk management
    stop_loss_pct: 0.05,      # 5% stop loss
    take_profit_pct: 0.15,   # 15% take profit
    
    # Signal windows
    polymarket_window_hours: 24,
    wikipedia_window_hours: 48
  ],
  
  polymarket: [
    # Topics to monitor
    watched_tags: ["science", "politics", "crypto", "sports"],
    min_volume: 10000,
    max_markets: 50
  ]
```

## Bot Lifecycle

1. **Setup Phase**
   - Initialize Wikistocks API client
   - Fetch initial portfolio state
   - Start Polymarket polling scheduler
   - Start Wikipedia monitoring scheduler

2. **Trading Loop** (every 30 seconds)
   - Poll Polymarket for trending markets
   - Fetch Wikipedia page views for related topics
   - Calculate sentiment scores
   - Execute trade decisions

3. **Monitoring**
   - Log all trades with rationale
   - Track win/loss ratio
   - Alert on API errors or unusual activity

## Dependencies

```elixir
defp deps do
  [
    {:httpoison, "~> 2.0"},
    {:jason, "~> 1.4"},
    {:dotenv, "~> 3.1"},
    {:quantum, "~> 3.0"},        # Job scheduler
    {:elixir_uuid, "~> 1.2"},   # UUID generation
    {:表中, "~> 0.1"}           # Optional: TableEx for state
  ]
end
```

## Next Steps

1. [ ] Implement `PolymarketClient` module
2. [ ] Implement `WikipediaClient` module  
3. [ ] Build `SentimentAnalyzer` with correlation logic
4. [ ] Create `TradingEngine` with position sizing
5. [ ] Add job scheduling for periodic data fetch
6. [ ] Implement trade logging and analytics
7. [ ] Add Telegram/Slack notifications

## Example Usage

```bash
# Run with environment variables
WS_USERNAME=user WS_PASSWORD=pass \
POLYMARKET_WATCHED_TAGS="science,politics" \
mix run --no-halt
```
