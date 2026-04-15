# Wikistocks Elixir Trading Bot

An Elixir trading bot for [Wikistocks](https://wikistocks.pires.gg/) with optional Polymarket-based predictive trading.

## Two Bot Modes

### 1. Simple Bot (Default)
Basic trading bot that buys when price < 350 and sells when price > 650.

### 2. Polymorphic Bot (`BOT_TYPE=polymorphic`)
Advanced bot that:
- Monitors Polymarket for trending prediction markets
- Extracts entity names from Polymarket questions
- Finds matching Wikistocks stocks
- Buys cheap stocks with positive Polymarket sentiment
- Sells stocks when sentiment turns negative

## Installation

```bash
mix deps.get
```

## Configuration

```bash
# Auth
WS_HOST=https://wikistocks.pires.gg/
WS_USERNAME=your_username
WS_PASSWORD=your_password
WS_AUTH_TOKEN=your_token  # Alternative to username/password

# Bot settings
BOT_TYPE=polymorphic  # or "simple" (default)

# Polymorphic bot only
POLYMARKET_WATCHED_TAGS=science,politics,crypto,sports
```

## Running

```bash
# Simple mode
mix run --no-halt

# Polymorphic mode (with Polymarket integration)
BOT_TYPE=polymorphic mix run --no-halt
```

## Polymorphic Bot Logic

```
Polymarket Question → Extract Entities → Match Wikistocks → Buy Cheap
```

**Buy conditions:**
- Stock price < 50 ku
- Polymarket sentiment > 0.1 (positive)
- Candidate score > 0.5 (based on volume + sentiment + price)
- Max position size: 15% of balance

**Sell conditions:**
- Stock price > 600 ku
- Polymarket sentiment < -0.2 (negative)

## Modules

| Module | Description |
|--------|-------------|
| `ApiClient` | Wikistocks API client |
| `Bot` | Simple trading bot |
| `PolymorphicBot` | Polymarket-aware trading bot |
| `PolymarketClient` | Prediction market data |
| `WikipediaClient` | Pageview analytics |
| `SentimentAnalyzer` | Trend correlation |

## Environment Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `WS_HOST` | wikistocks.pires.gg | API host |
| `WS_USERNAME` | - | Login username |
| `WS_PASSWORD` | - | Login password |
| `WS_AUTH_TOKEN` | - | Auth token (alternative) |
| `BOT_TYPE` | simple | Bot mode |
| `POLYMARKET_WATCHED_TAGS` | science,politics,crypto,sports | Tags to monitor |
