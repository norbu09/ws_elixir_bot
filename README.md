# Wikistocks Elixir Trading Bot

A predictive trading bot for [Wikistocks](https://wikistocks.pires.gg/) built in Elixir.

## What is Wikistocks?

[Wikistocks](https://wikistocks.pires.gg/) is a fictional trading platform where stocks are tied to Wikipedia article popularity. As Wikipedia page views increase, stock prices rise. This bot predicts price movements using external data sources and executes trades automatically.

## Features

### Multiple Data Sources
- **Polymarket API** - Trending prediction markets to identify hot topics
- **CoinGecko API** - Trending cryptocurrencies 
- **Direct Stock Discovery** - Searches for cheap stocks directly

### Trading Strategies
- **Polymorphic Mode** - Uses prediction markets + trending data to find undervalued stocks
- **Simple Mode** - Basic buy low / sell high strategy

### Safety Features
- **Rate Limiting** - Respects Wikistocks' 180 req/min limit
- **Retry Logic** - Automatically waits on 429 responses
- **Position Sizing** - Max 15% of balance per position

## Installation

```bash
# Clone or navigate to the project
cd ws-elixir-bot

# Install dependencies
mix deps.get

# Compile
mix compile
```

## Configuration

### Environment Variables

| Variable | Required | Default | Description |
|----------|----------|---------|-------------|
| `WS_HOST` | No | `https://wikistocks.pires.gg/` | Wikistocks API host |
| `WS_USERNAME` | Yes* | - | Wikistocks username |
| `WS_PASSWORD` | Yes* | - | Wikistocks password |
| `WS_AUTH_TOKEN` | Yes* | - | Pre-generated auth token |
| `BOT_TYPE` | No | `simple` | Bot mode: `simple` or `polymorphic` |
| `POLYMARKET_WATCHED_TAGS` | No | `science,politics,crypto,sports` | Polymarket tags to monitor |

*Either `WS_AUTH_TOKEN` or both `WS_USERNAME` and `WS_PASSWORD` are required.

### Example .env file

```bash
WS_HOST=https://wikistocks.pires.gg/
WS_USERNAME=your_username
WS_PASSWORD=your_password
BOT_TYPE=polymorphic
POLYMARKET_WATCHED_TAGS=science,politics,crypto,sports,tech
```

## Running the Bot

### Simple Mode (Basic Trading)
```bash
mix run --no-halt
```

Buys when price < 350 ku, sells when price > 650 ku.

### Polymorphic Mode (Predictive Trading)
```bash
BOT_TYPE=polymorphic mix run --no-halt
```

Uses Polymarket and CoinGecko data to predict price movements and find cheap stocks under 50 ku.

## Bot Modes

### Simple Bot
The original trading strategy:
- Monitors Wikistock price
- Buys shares when price drops below 350 ku
- Sells shares when price rises above 650 ku

### Polymorphic Bot
Advanced predictive trading:
1. **Polymarket Analysis** - Fetches trending prediction markets
2. **CoinGecko Trending** - Gets hot cryptocurrencies
3. **Direct Stock Search** - Finds cheap stocks under 50 ku
4. **Correlation Scoring** - Combines signals for trade decisions
5. **Automated Trading** - Executes buy/sell based on confidence

## How It Works

```
┌─────────────────────────────────────────────────────────────┐
│                    POLYMORPHIC BOT                           │
├─────────────────────────────────────────────────────────────┤
│                                                             │
│  ┌─────────────┐    ┌──────────────┐    ┌──────────────┐  │
│  │ Polymarket │    │  CoinGecko   │    │   Direct     │  │
│  │  (Trending)│    │  (Trending)  │    │   Search     │  │
│  └──────┬──────┘    └──────┬───────┘    └──────┬───────┘  │
│         └─────────┬────────┴─────────────────────┘         │
│                   ▼                                        │
│         ┌─────────────────┐                                │
│         │  Sentiment      │                                │
│         │  Analysis       │                                │
│         └────────┬────────┘                                │
│                  │                                        │
│                  ▼                                        │
│         ┌─────────────────┐                                │
│         │  Stock Matcher   │ ◄── Finds cheap stocks < 50ku │
│         └────────┬────────┘                                │
│                  │                                        │
│                  ▼                                        │
│         ┌─────────────────┐                                │
│         │ Trade Executor  │                                │
│         └─────────────────┘                                │
│                                                             │
└─────────────────────────────────────────────────────────────┘
```

## API Rate Limits

Wikistocks allows **180 requests per minute**. This bot:
- Limits requests to 150/min to stay safe
- Adds 350ms minimum delay between requests
- Handles 429 responses with automatic retry
- Uses `Retry-After` header when available

## Trade Decision Logic

| Signal | Condition | Action |
|--------|----------|--------|
| Polymarket bullish + Price < 50 | Confirmed trend | BUY |
| CoinGecko trending + Price < 50 | Hot topic | BUY |
| Price > 600 + Sentiment negative | Overvalued | SELL |
| No signals | Uncertain | HOLD |

## Project Structure

```
ws-elixir-bot/
├── lib/
│   └── ws_elixir_bot/
│       ├── api_client.ex              # Wikistocks API client
│       ├── bot.ex                    # Simple trading bot
│       ├── polymorphic_bot.ex        # Predictive trading bot
│       ├── application.ex            # Supervisor setup
│       ├── notifications.ex          # SSE notifications
│       ├── external_api_clients/
│       │   ├── polymarket_client.ex  # Polymarket API
│       │   ├── trending_client.ex    # CoinGecko API
│       │   └── wikipedia_client.ex   # Pageview analytics
│       └── services/
│           └── sentiment_analyzer.ex # Trend analysis
├── config/
│   └── config.exs                   # Configuration
├── mix.exs                          # Dependencies
└── README.md                        # This file
```

## Configuration Options

### Trading Parameters (config/config.exs)

```elixir
config :ws_elixir_bot,
  host: "https://wikistocks.pires.gg/",
  
  trading: [
    high_confidence_threshold: 0.7,
    moderate_confidence_threshold: 0.4,
    max_position_size: 0.15,     # 15% of balance per trade
    min_position_size: 0.05,     # 5% minimum
    stop_loss_pct: 0.05,         # 5% stop loss
    take_profit_pct: 0.15,      # 15% take profit
  ],

  polymarket: [
    watched_tags: ["science", "politics", "crypto", "sports"],
    min_volume: 10_000,          # Min volume to consider
    max_markets: 50,
    cache_ttl: 30_000,          # Cache for 30 seconds
  ]
```

## Troubleshooting

### Rate Limit Errors
If you see 429 errors, the bot will automatically wait and retry. If issues persist, reduce tick frequency or check if multiple bots are running.

### No Stocks Found
- Verify your Wikistocks credentials
- Check Polymarket/CoinGecko APIs are accessible
- Try running with `BOT_TYPE=simple` first

### Authentication Failed
- Ensure `WS_USERNAME` and `WS_PASSWORD` are correct
- Or set `WS_AUTH_TOKEN` directly if you have a valid token

## Related Projects

- [Wikistocks JS/Bun Template](https://github.com/onelikeandidie/ws-js-bun-template) - Original JavaScript implementation
- [Wikistocks Go Template](https://codeberg.org/onelikeandidie/ws-go-template) - Go implementation

## Disclaimer

This bot is for educational purposes. Cryptocurrency and prediction market trading carries significant risk. Always do your own research and never invest more than you can afford to lose.

## License

MIT License - See LICENSE file for details.

## Links

- [Wikistocks](https://wikistocks.pires.gg/)
- [Polymarket API Docs](https://docs.polymarket.com/)
- [CoinGecko API](https://www.coingecko.com/en/api)
- [Wikipedia Analytics API](https://doc.wikimedia.org/generated-data-platform/aqs/analytics-api/)
