defmodule WsElixirBot.PolymorphicBot do
  use GenServer
  alias WsElixirBot.ApiClient
  alias WsElixirBot.ExternalApiClients.PolymarketClient
  alias WsElixirBot.ExternalApiClients.TrendingClient

  @tick_interval 30_000
  @polymarket_check_interval 5
  @max_buy_price 50
  @min_polymarket_volume 10_000
  @max_position_pct 0.15
  @search_results_limit 10
  @cheap_stocks_check_interval 10
  @direct_search_interval 15

  defstruct [
    :balance,
    :portfolio,
    :ticks,
    :polymarket_mentions,
    :trending_entities,
    :last_polymarket_check,
    :last_trending_check,
    :last_cheap_stocks_check,
    :candidates,
    :cheap_stocks
  ]

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, %__MODULE__{}, name: __MODULE__)
  end

  def init(state) do
    Process.send_after(self(), :setup, 0)
    {:ok, state}
  end

  def handle_info(:setup, state) do
    log("===========================================")
    log("  POLYMORPHIC TRADING BOT - INITIALIZING")
    log("===========================================")

    case ApiClient.request_csrf_token() do
      {:ok, _csrf_token} ->
        log("✓ CSRF token obtained from Wikistocks")

        _auth_token =
          case System.get_env("WS_AUTH_TOKEN") do
            nil ->
              username = System.get_env("WS_USERNAME")
              password = System.get_env("WS_PASSWORD")

              if is_nil(username) or is_nil(password) do
                log("✗ WS_USERNAME and WS_PASSWORD not set - cannot authenticate")
                System.halt(1)
              end

              log("Attempting login with username: #{username}")

              case ApiClient.login(username, password) do
                {:ok, token} ->
                  log("✓ Login successful! Got auth token: #{String.slice(token, 0, 20)}...")
                  token

                {:error, reason} ->
                  log("✗ Login failed: #{inspect(reason)}")
                  System.halt(1)
              end

            token ->
              log("✓ Using provided auth token (starts with: #{String.slice(token, 0, 10)}...)")
              ApiClient.set_auth_token(token)
              token
          end

        log("Polymorphic Bot is ready!")
        log("  - Will check Polymarket every #{@polymarket_check_interval} ticks")
        log("  - Will check CoinGecko trending every #{@cheap_stocks_check_interval} ticks")
        log("  - Will search stocks directly every #{@direct_search_interval} ticks")
        log("  - Max buy price: #{@max_buy_price} ku")
        log("  - Min Polymarket volume: #{@min_polymarket_volume}")
        log("  - Max position size: #{@max_position_pct * 100}% of balance")

        new_state = %{
          state
          | balance: 0,
            portfolio: %{},
            ticks: 0,
            polymarket_mentions: %{},
            trending_entities: [],
            last_polymarket_check: nil,
            last_trending_check: nil,
            last_cheap_stocks_check: nil,
            candidates: [],
            cheap_stocks: []
        }

        Process.send_after(self(), :tick, 0)
        {:noreply, new_state}

      {:error, reason} ->
        log("✗ Failed to get CSRF token: #{inspect(reason)}")
        System.halt(1)
    end
  end

  def handle_info(:tick, state) do
    tick_num = state.ticks + 1
    log_separator()
    log("TICK #{tick_num} - #{format_time()}")

    state = fetch_balance(state)
    state = maybe_check_polymarket(state)
    state = maybe_check_trending(state)
    state = maybe_discover_cheap_stocks(state)
    state = evaluate_candidates(state)
    state = execute_trades(state)
    state = log_portfolio(state)

    Process.send_after(self(), :tick, @tick_interval)
    {:noreply, %{state | ticks: tick_num}}
  end

  defp fetch_balance(state) do
    case ApiClient.get_balance() do
      {:ok, balance} ->
        log("Balance: #{balance} ku")
        %{state | balance: balance}

      _ ->
        log("⚠ Could not fetch balance")
        state
    end
  end

  defp maybe_check_polymarket(state) do
    should_check =
      is_nil(state.last_polymarket_check) or
        state.ticks == 0 or
        rem(state.ticks, @polymarket_check_interval) == 0

    if should_check do
      log("")
      log(">>> ANALYZING POLYMARKET TRENDING MARKETS")
      log("-" |> String.pad_trailing(50, "-"))

      case PolymarketClient.get_trending_markets() do
        {:ok, markets} ->
          log("Found #{length(markets)} trending markets on Polymarket")
          mentions = extract_entity_mentions(markets)
          log("Extracted #{map_size(mentions)} unique entity mentions")
          log("Top mentions by volume:")

          mentions
          |> Enum.sort_by(fn {_, data} -> data.volume end, :desc)
          |> Enum.take(5)
          |> Enum.each(fn {entity, data} ->
            sentiment_emoji = if data.sentiment > 0, do: "📈", else: "📉"

            log(
              "  #{sentiment_emoji} #{entity}: #{format_volume(data.volume)} traded, sentiment: #{r(data.sentiment, 3)}"
            )
          end)

          %{state | polymarket_mentions: mentions, last_polymarket_check: DateTime.utc_now()}

        error ->
          log("✗ Failed to fetch Polymarket data: #{inspect(error)}")
          state
      end
    else
      log("Polymarket data still fresh (checked #{time_ago(state.last_polymarket_check)} ago)")
      state
    end
  end

  defp maybe_check_trending(state) do
    should_check =
      is_nil(state.last_trending_check) or
        rem(state.ticks, @cheap_stocks_check_interval) == 0

    if should_check do
      log("")
      log(">>> CHECKING COINGECKO TRENDING")

      case TrendingClient.get_trending() do
        {:ok, entities} ->
          log("Found #{length(entities)} trending entities from CoinGecko")

          entities
          |> Enum.take(5)
          |> Enum.each(fn e ->
            log("  🪙 #{e.name} (#{e.symbol}) - Rank: #{e.market_cap_rank}")
          end)

          %{state | trending_entities: entities, last_trending_check: DateTime.utc_now()}

        _ ->
          state
      end
    else
      state
    end
  end

  defp maybe_discover_cheap_stocks(state) do
    should_check =
      is_nil(state.last_cheap_stocks_check) or
        rem(state.ticks, @direct_search_interval) == 0

    if should_check do
      log("")
      log(">>> DISCOVERING CHEAP STOCKS (< #{@max_buy_price} ku)")

      cheap = discover_cheap_stocks()
      log("Found #{length(cheap)} cheap stocks")

      %{state | cheap_stocks: cheap, last_cheap_stocks_check: DateTime.utc_now()}
    else
      state
    end
  end

  defp discover_cheap_stocks() do
    all_cheap = []

    search_terms = [
      "bitcoin",
      "dogecoin",
      "cardano",
      "solana",
      "xrp",
      "polkadot",
      "avalanche",
      "chainlink",
      "polygon",
      "tron",
      "litecoin",
      "binance",
      "ethereum",
      "shiba",
      "pepe",
      "floki",
      "gta",
      "crypto",
      "stock",
      "game",
      "sport",
      "music",
      "ai",
      "tesla",
      "apple",
      "nvidia",
      "meta",
      "amazon",
      "google"
    ]

    Enum.reduce(search_terms, all_cheap, fn term, acc ->
      case ApiClient.list_stocks(nil, term) do
        {:ok, %{"stocks" => stocks}} when is_list(stocks) and length(stocks) > 0 ->
          Enum.reduce(stocks, acc, fn stock, inner_acc ->
            article = stock["article"] || stock["name"] || ""

            case ApiClient.get_stock_details(article, ["price"]) do
              {:ok, details} ->
                buy_price = details["buy_price"] || 9999

                if buy_price <= @max_buy_price do
                  [
                    %{
                      name: stock["name"] || article,
                      article: article,
                      buy_price: buy_price,
                      sell_price: details["sell_price"] || buy_price,
                      score: 0.5 + (1 - buy_price / @max_buy_price) * 0.5,
                      source: "direct"
                    }
                    | inner_acc
                  ]
                else
                  inner_acc
                end

              _ ->
                inner_acc
            end
          end)

        _ ->
          acc
      end
    end)
    |> Enum.sort_by(& &1.score, :desc)
    |> Enum.take(20)
  end

  defp extract_entity_mentions(markets) do
    Enum.reduce(markets, %{}, fn market, acc ->
      question = market["question"] || ""
      volume = market["volumeNum"] || 0

      if volume >= @min_polymarket_volume do
        entities = extract_entities_from_question(question)

        Enum.reduce(entities, acc, fn entity, inner_acc ->
          existing = Map.get(inner_acc, entity, %{volume: 0, markets: [], sentiment: 0})

          new_sentiment =
            (existing.sentiment * length(existing.markets) + calculate_sentiment(market)) /
              (length(existing.markets) + 1)

          Map.put(inner_acc, entity, %{
            volume: existing.volume + volume,
            markets: [question | existing.markets],
            sentiment: new_sentiment
          })
        end)
      else
        acc
      end
    end)
  end

  defp extract_entities_from_question(question) do
    words = String.split(question, ~r/[\s\-_?]+/, trim: true)

    potential_entities =
      words
      |> Enum.filter(fn w -> String.length(w) > 3 end)
      |> Enum.filter(fn w -> not skip_word?(w) end)
      |> Enum.map(&String.trim/1)
      |> Enum.map(&String.replace(&1, ~r/[^a-zA-Z0-9]/, ""))
      |> Enum.filter(fn w -> String.length(w) > 2 end)
      |> Enum.uniq()

    potential_entities
  end

  defp skip_word?(word) do
    skip_words = ~w(
      will before after when what who how which where
      this that these those have has been being were was
      with from your their its the and are was were for not
      all can its but out over into more most some any each
      both few more most other such than too very just also
      only same even new now well still should could would
      might must shall may does did done make made given
    )

    word in skip_words
  end

  defp calculate_sentiment(market) do
    change_1h = market["oneHourPriceChange"] || 0
    change_24h = market["oneDayPriceChange"] || 0
    (change_1h * 0.3 + change_24h * 0.7) |> clamp(-1.0, 1.0)
  end

  defp evaluate_candidates(state) do
    log("")
    log(">>> SEARCHING FOR MATCHING WIKISTOCKS")

    candidates =
      state.polymarket_mentions
      |> Enum.flat_map(fn {entity, data} ->
        stock_article = normalize_article_name(entity)
        results = []

        result =
          case ApiClient.find_stock(stock_article) do
            {:ok, stock} ->
              log("  🔍 Polymarket exact match: #{stock["name"]} (#{stock_article})")
              build_candidate(stock, stock_article, entity, data, 1.5)

            _ ->
              nil
          end

        results = if result, do: [result], else: results

        case ApiClient.list_stocks(nil, stock_article) do
          {:ok, %{"stocks" => stocks}} when is_list(stocks) and length(stocks) > 0 ->
            log("  🔍 Polymarket search: '#{stock_article}' -> #{length(stocks)} stocks")

            search_results =
              stocks
              |> Enum.take(@search_results_limit)
              |> Enum.map(fn stock ->
                article = stock["article"] || stock["name"] || ""
                build_candidate(stock, article, entity, data, 1.0)
              end)
              |> Enum.filter(&(&1 != nil))

            results ++ search_results

          _ ->
            results
        end
      end)
      |> Enum.concat(
        Enum.map(state.trending_entities, fn entity ->
          stock_article = entity.article
          results = []

          result =
            case ApiClient.find_stock(stock_article) do
              {:ok, stock} ->
                log("  🪙 CoinGecko match: #{stock["name"]} (#{stock_article})")
                data = %{volume: 0, sentiment: 0.3, markets: ["coingecko"]}
                build_candidate(stock, stock_article, entity.name, data, 1.2)

              _ ->
                nil
            end

          if result, do: [result], else: []
        end)
      )
      |> Enum.concat(
        Enum.map(state.cheap_stocks, fn cheap ->
          log("  💰 Cheap stock found: #{cheap.name} (#{cheap.article}) - #{cheap.buy_price} ku")

          [
            %{
              entity: cheap.name,
              article: cheap.article,
              name: cheap.name,
              volume: 0,
              sentiment: 0.2,
              buy_price: cheap.buy_price,
              sell_price: cheap.sell_price,
              holdings: 0,
              score: cheap.score
            }
          ]
        end)
      )
      |> Enum.filter(&(&1 != nil))
      |> Enum.sort_by(& &1.score, :desc)
      |> Enum.take(10)

    log("Total candidates: #{length(candidates)}")
    %{state | candidates: candidates}
  end

  defp build_candidate(stock, article, entity, data, _score_boost) do
    price_data = get_stock_price_data(article)

    if price_data && price_data.buy_price <= @max_buy_price do
      score = calculate_candidate_score(data, price_data)

      log(
        "     Price: #{price_data.buy_price} ku | Sentiment: #{r(data.sentiment, 3)} | Score: #{r(score, 3)}"
      )

      %{
        entity: entity,
        article: article,
        name: stock["name"] || article,
        volume: data.volume,
        sentiment: data.sentiment,
        buy_price: price_data.buy_price,
        sell_price: price_data.sell_price,
        holdings: price_data.holdings,
        score: score
      }
    else
      if price_data && price_data.buy_price > @max_buy_price do
        log("     ⏭ Too expensive: #{price_data.buy_price} ku (max: #{@max_buy_price})")
      end

      nil
    end
  end

  defp normalize_article_name(name) do
    name
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]/, "_")
    |> String.trim("_")
  end

  defp get_stock_price_data(article) do
    case ApiClient.get_stock_details(article, ["price", "holdings"]) do
      {:ok, details} ->
        %{
          buy_price: details["buy_price"],
          sell_price: details["sell_price"],
          holdings: details["holdings"] || 0
        }

      _ ->
        nil
    end
  end

  defp calculate_candidate_score(data, price_data) do
    volume_score = min(data.volume / 500_000, 1.0) * 0.4
    sentiment_score = ((data.sentiment || 0) + 1) / 2 * 0.3
    price_score = (1 - price_data.buy_price / 1000) * 0.3

    volume_score + sentiment_score + max(price_score, 0)
  end

  defp execute_trades(state) do
    log("")
    log(">>> EVALUATING TRADE DECISIONS")

    if Enum.empty?(state.candidates) do
      log("  No candidates to trade")
      state
    else
      Enum.each(state.candidates, fn c ->
        log_trade_decision(c, state)
      end)

      Enum.reduce(state.candidates, state, fn candidate, acc_state ->
        cond do
          candidate.buy_price < @max_buy_price and
            candidate.sentiment > 0.1 and
              candidate.score > 0.5 ->
            maybe_buy_candidate(candidate, acc_state)

          candidate.sell_price > 600 and
            candidate.holdings > 0 and
              candidate.sentiment < -0.2 ->
            maybe_sell_candidate(candidate, acc_state)

          true ->
            acc_state
        end
      end)
    end
  end

  defp log_trade_decision(candidate, state) do
    available = state.balance * @max_position_pct

    buy_reasons = []

    buy_reasons =
      if candidate.buy_price < @max_buy_price,
        do: ["price < #{@max_buy_price} ku" | buy_reasons],
        else: buy_reasons

    buy_reasons =
      if candidate.sentiment > 0.1,
        do: ["sentiment positive (#{r(candidate.sentiment, 2)})" | buy_reasons],
        else: buy_reasons

    buy_reasons =
      if candidate.score > 0.5,
        do: ["score #{r(candidate.score, 2)} > 0.5" | buy_reasons],
        else: buy_reasons

    buy_reasons =
      if available >= candidate.buy_price,
        do: ["can afford (#{r(available, 0)} ku available)" | buy_reasons],
        else: buy_reasons

    sell_reasons = []

    sell_reasons =
      if candidate.sell_price > 600, do: ["price > 600 ku" | sell_reasons], else: sell_reasons

    sell_reasons =
      if candidate.holdings > 0,
        do: ["holding #{candidate.holdings} shares" | sell_reasons],
        else: sell_reasons

    sell_reasons =
      if candidate.sentiment < -0.2,
        do: ["sentiment negative (#{r(candidate.sentiment, 2)})" | sell_reasons],
        else: sell_reasons

    decision =
      cond do
        length(buy_reasons) == 4 -> "🟢 BUY"
        length(sell_reasons) == 3 -> "🔴 SELL"
        candidate.holdings > 0 -> "🟡 HOLD (have shares)"
        true -> "⚪ HOLD"
      end

    log("  #{decision} #{candidate.name}")

    log(
      "     Price: #{candidate.buy_price} -> #{candidate.sell_price} ku | Score: #{r(candidate.score, 2)}"
    )

    log(
      "     Polymarket volume: #{format_volume(candidate.volume)} | Sentiment: #{r(candidate.sentiment, 2)}"
    )

    cond do
      length(buy_reasons) == 4 -> log("     → Will BUY: #{Enum.join(buy_reasons, ", ")}")
      length(sell_reasons) == 3 -> log("     → Will SELL: #{Enum.join(sell_reasons, ", ")}")
      true -> :ok
    end
  end

  defp maybe_buy_candidate(candidate, state) do
    available_balance = state.balance * @max_position_pct
    cost = candidate.buy_price

    if available_balance >= cost and cost > 0 do
      log("")
      log("💰 EXECUTING BUY ORDER")
      log("  Stock: #{candidate.name}")
      log("  Price: #{cost} ku")
      log("  Cost: #{cost} ku (using #{r(cost / state.balance * 100, 1)}% of balance)")

      case ApiClient.buy_stock(candidate.article, 1) do
        {:ok, _} ->
          log("  ✅ Order filled! Bought 1 share of #{candidate.article}")
          log("  New balance: #{state.balance - cost} ku")

          new_portfolio =
            Map.update(
              state.portfolio,
              candidate.article,
              %{
                entity: candidate.entity,
                quantity: 1,
                avg_buy_price: cost,
                bought_at: DateTime.utc_now()
              },
              fn existing ->
                %{
                  existing
                  | quantity: existing.quantity + 1,
                    avg_buy_price:
                      (existing.avg_buy_price * existing.quantity + cost) /
                        (existing.quantity + 1)
                }
              end
            )

          %{state | balance: state.balance - cost, portfolio: new_portfolio}

        {:error, {:bad_request, msg}} ->
          log("  ❌ Order rejected: #{msg}")
          state

        error ->
          log("  ❌ Order failed: #{inspect(error)}")
          state
      end
    else
      log(
        "  ⏭ Skipping #{candidate.name} - insufficient funds (#{r(available_balance, 0)} ku available, need #{cost} ku)"
      )

      state
    end
  end

  defp maybe_sell_candidate(candidate, state) do
    log("")
    log("💵 EXECUTING SELL ORDER")
    log("  Stock: #{candidate.name}")
    log("  Current holdings: #{candidate.holdings}")

    avg_price = state.portfolio[candidate.article][:avg_buy_price] || 0
    profit = candidate.sell_price - avg_price
    profit_pct = if avg_price > 0, do: r(profit / avg_price * 100, 1), else: 0

    log("  Sell price: #{candidate.sell_price} ku (avg buy: #{r(avg_price)} ku)")
    log("  Expected profit: #{r(profit)} ku (#{profit_pct}%)")

    case ApiClient.sell_stock(candidate.article, 1) do
      {:ok, _} ->
        log("  ✅ Order filled! Sold 1 share")
        log("  Profit realized: #{r(profit)} ku")

        new_portfolio =
          Map.update(state.portfolio, candidate.article, %{}, fn existing ->
            %{existing | quantity: existing.quantity - 1}
          end)
          |> Enum.filter(fn {_, v} -> v.quantity > 0 end)
          |> Map.new()

        %{state | balance: state.balance + candidate.sell_price, portfolio: new_portfolio}

      error ->
        log("  ❌ Order failed: #{inspect(error)}")
        state
    end
  end

  defp log_portfolio(state) do
    log("")
    log(">>> PORTFOLIO STATUS")

    if map_size(state.portfolio) == 0 do
      log("  No positions held")
    else
      state.portfolio
      |> Enum.each(fn {article, pos} ->
        price_data = get_stock_price_data(article)
        current_value = if price_data, do: price_data.sell_price * pos.quantity, else: 0
        cost_basis = pos.avg_buy_price * pos.quantity
        profit = current_value - cost_basis
        profit_pct = if cost_basis > 0, do: r(profit / cost_basis * 100, 1), else: 0

        log("  📦 #{pos.entity}")
        log("     Qty: #{pos.quantity} | Avg cost: #{r(pos.avg_buy_price)} ku")

        log(
          "     Current: #{current_value} ku | P/L: #{if profit >= 0, do: "+", else: ""}#{r(profit)} ku (#{profit_pct}%)"
        )
      end)
    end

    log("")
    log("  Cash: #{state.balance} ku")

    total_invested =
      state.portfolio |> Enum.reduce(0, fn {_, p}, acc -> acc + p.avg_buy_price * p.quantity end)

    log("  Invested: #{r(total_invested)} ku")
    log("  Total: #{r(state.balance + total_invested)} ku")
    log("")
    state
  end

  defp log(msg) do
    IO.puts("[#{format_time()}] #{msg}")
  end

  defp log_separator do
    IO.puts("")
  end

  defp format_time do
    {{y, m, d}, {h, mi, s}} = :erlang.localtime()
    "#{y}-#{pad(m)}-#{pad(d)} #{pad(h)}:#{pad(mi)}:#{pad(s)}"
  end

  defp pad(n) when n < 10, do: "0#{n}"
  defp pad(n), do: "#{n}"

  defp r(value, decimals \\ 2), do: Float.round(value * 1.0, decimals)

  defp format_volume(v) when is_number(v) do
    if v >= 1_000_000 do
      "#{r(v / 1_000_000, 2)}M"
    else
      if v >= 1_000 do
        "#{r(v / 1_000, 1)}K"
      else
        "#{r(v, 0)}"
      end
    end
  end

  defp format_volume(_), do: "0"

  defp time_ago(nil), do: "never"

  defp time_ago(datetime) do
    seconds = DateTime.diff(DateTime.utc_now(), datetime, :second)
    if seconds < 60, do: "#{seconds}s", else: "#{div(seconds, 60)}m"
  end

  defp clamp(value, min, _max) when value < min, do: min
  defp clamp(value, _min, max) when value > max, do: max
  defp clamp(value, _, _), do: value
end
