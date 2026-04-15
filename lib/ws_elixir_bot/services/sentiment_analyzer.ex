defmodule WsElixirBot.Services.SentimentAnalyzer do
  alias WsElixirBot.Services.SentimentAnalyzer

  @type sentiment_score :: float()
  @type trend_direction :: :bullish | :bearish | :neutral

  @type market_data :: %{
          question: String.t(),
          volume: number(),
          price_change_1h: float(),
          price_change_24h: float(),
          outcome_prices: [float()]
        }

  @type page_view_data :: %{
          views: list(),
          velocity: float(),
          spike_detected: boolean()
        }

  defstruct [
    :polymarket_sentiment,
    :wikipedia_velocity,
    :correlation_score,
    :confidence
  ]

  @spec analyze(list(), list()) :: %SentimentAnalyzer{}
  def analyze(polymarket_markets, wikipedia_data) do
    poly_sentiment = calculate_polymarket_sentiment(polymarket_markets)
    wiki_velocity = calculate_wikipedia_velocity(wikipedia_data)

    {correlation, confidence} =
      calculate_correlation_and_confidence(
        poly_sentiment,
        wiki_velocity,
        polymarket_markets
      )

    %SentimentAnalyzer{
      polymarket_sentiment: poly_sentiment,
      wikipedia_velocity: wiki_velocity,
      correlation_score: correlation,
      confidence: confidence
    }
  end

  @spec calculate_polymarket_sentiment(list()) :: sentiment_score()
  def calculate_polymarket_sentiment([]), do: 0.0

  def calculate_polymarket_sentiment(markets) do
    scores = Enum.map(markets, &compute_market_sentiment/1)
    Enum.sum(scores) / length(scores)
  end

  defp compute_market_sentiment(market) do
    price_change_1h = market["oneHourPriceChange"] || 0.0
    price_change_24h = market["oneDayPriceChange"] || 0.0
    volume = market["volumeNum"] || 0
    max_volume = 1_000_000

    volume_factor = min(volume / max_volume, 1.0)

    price_1h_score = clamp(price_change_1h * 10, -1.0, 1.0)
    price_24h_score = clamp(price_change_24h * 5, -1.0, 1.0)

    weighted_score = (price_1h_score * 0.4 + price_24h_score * 0.6) * (0.5 + 0.5 * volume_factor)
    clamp(weighted_score, -1.0, 1.0)
  end

  @spec calculate_wikipedia_velocity(list()) :: float()
  def calculate_wikipedia_velocity([]), do: 0.0

  def calculate_wikipedia_velocity(page_views) when is_list(page_views) do
    recent = Enum.take(page_views, 3)
    older = Enum.take(page_views, 14) |> Enum.drop(3)

    recent_avg = average_views(recent)
    older_avg = average_views(older)

    if older_avg > 0 do
      velocity = (recent_avg - older_avg) / older_avg
      clamp(velocity, -1.0, 1.0)
    else
      0.0
    end
  end

  def calculate_wikipedia_velocity(%{velocity: velocity}), do: velocity

  defp average_views([]), do: 0

  defp average_views(views) do
    total =
      Enum.reduce(views, 0, fn v, acc ->
        acc + if is_map(v), do: Map.get(v, "views", 0), else: v[:views] || 0
      end)

    total / max(length(views), 1)
  end

  @spec detect_trend_direction(sentiment_score(), float()) :: trend_direction()
  def detect_trend_direction(_poly_sentiment, wiki_velocity) when abs(wiki_velocity) < 0.1 do
    :neutral
  end

  def detect_trend_direction(poly_sentiment, wiki_velocity) do
    combined = poly_sentiment * 0.6 + wiki_velocity * 0.4

    cond do
      combined > 0.2 -> :bullish
      combined < -0.2 -> :bearish
      true -> :neutral
    end
  end

  @spec calculate_correlation_and_confidence(sentiment_score(), float(), list()) ::
          {float(), float()}
  defp calculate_correlation_and_confidence(poly_sentiment, wiki_velocity, markets) do
    poly_dir = if poly_sentiment > 0, do: 1, else: if(poly_sentiment < 0, do: -1, else: 0)
    wiki_dir = if wiki_velocity > 0, do: 1, else: if(wiki_velocity < 0, do: -1, else: 0)

    correlation = if poly_dir == wiki_dir and poly_dir != 0, do: 1.0, else: 0.0

    volume_sum = Enum.reduce(markets, 0, fn m, acc -> acc + (m["volumeNum"] || 0) end)
    volume_confidence = clamp(volume_sum / 100_000, 0, 1)

    trend_confidence = if poly_dir == wiki_dir, do: 1.0, else: 0.5

    confidence = volume_confidence * 0.4 + trend_confidence * 0.6
    {correlation, clamp(confidence, 0.0, 1.0)}
  end

  @spec get_trade_decision(%SentimentAnalyzer{}, number(), number()) :: :buy | :sell | :hold
  def get_trade_decision(%SentimentAnalyzer{} = sentiment, current_price, entry_price)
      when is_number(current_price) and is_number(entry_price) do
    cond do
      sentiment.confidence < 0.4 -> :hold
      sentiment.polymarket_sentiment > 0.3 and sentiment.wikipedia_velocity > 0.1 -> :buy
      sentiment.polymarket_sentiment < -0.3 and sentiment.wikipedia_velocity < -0.1 -> :sell
      true -> :hold
    end
  end

  defp clamp(value, min, _max) when value < min, do: min
  defp clamp(value, _min, max) when value > max, do: max
  defp clamp(value, _, _), do: value
end
