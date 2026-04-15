defmodule WsElixirBot.Bot do
  use GenServer
  alias WsElixirBot.ApiClient

  @stock_article "Wikistock"
  @buy_threshold 350
  @sell_threshold 650
  @tick_interval 2_500
  @price_update_interval 10
  @balance_update_interval 20

  defstruct [:balance, :buy_price, :sell_price, :holdings, :ticks]

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, %__MODULE__{}, name: __MODULE__)
  end

  def init(state) do
    Process.send_after(self(), :setup, 0)
    {:ok, state}
  end

  def handle_info(:setup, state) do
    IO.puts("Setting up bot...")

    case ApiClient.request_csrf_token() do
      {:ok, _csrf_token} ->
        IO.puts("CSRF token obtained")

        _auth_token =
          case System.get_env("WS_AUTH_TOKEN") do
            nil ->
              username = System.get_env("WS_USERNAME")
              password = System.get_env("WS_PASSWORD")

              if is_nil(username) or is_nil(password) do
                IO.puts("WS_USERNAME and WS_PASSWORD not set, cannot authenticate")
                System.halt(1)
              end

              case ApiClient.login(username, password) do
                {:ok, token} ->
                  IO.puts("Login successful")
                  IO.puts("Token: #{token}")
                  token

                {:error, reason} ->
                  IO.puts("Login failed: #{inspect(reason)}")
                  System.halt(1)
              end

            token ->
              ApiClient.set_auth_token(token)
              IO.puts("Using provided auth token")
              token
          end

        new_state = %{state | balance: 0, buy_price: 0, sell_price: 0, holdings: 0, ticks: 0}
        Process.send_after(self(), :tick, 0)
        {:noreply, new_state}

      {:error, reason} ->
        IO.puts("Failed to get CSRF token: #{inspect(reason)}")
        System.halt(1)
    end
  end

  def handle_info(:tick, state) do
    state = fetch_data(state)

    state =
      cond do
        state.ticks > 0 && rem(state.ticks, @price_update_interval) == 0 ->
          state = fetch_price_and_holdings(state)

          IO.puts(
            "Buy price: #{state.buy_price}, Sell price: #{state.sell_price}, Holdings: #{state.holdings}"
          )

          state

        state.ticks > 0 && rem(state.ticks, @balance_update_interval) == 0 ->
          state = fetch_balance(state)
          IO.puts("Current balance: #{state.balance}")
          state

        true ->
          state
      end

    state = maybe_buy(state)
    state = maybe_sell(state)

    new_ticks = state.ticks + 1
    Process.send_after(self(), :tick, @tick_interval)
    {:noreply, %{state | ticks: new_ticks}}
  end

  defp fetch_data(state) do
    case ApiClient.get_stock_price(@stock_article) do
      {:ok, %{"buy_price" => buy, "sell_price" => sell}} ->
        %{state | buy_price: buy, sell_price: sell}

      {:error, reason} ->
        IO.puts("Failed to fetch price: #{inspect(reason)}")
        state
    end
  end

  defp fetch_price_and_holdings(state) do
    with {:ok, %{"buy_price" => buy, "sell_price" => sell}} <-
           ApiClient.get_stock_price(@stock_article),
         {:ok, details} <- ApiClient.get_stock_details(@stock_article, ["holdings"]) do
      %{state | buy_price: buy, sell_price: sell, holdings: details["holdings"] || 0}
    else
      {:error, reason} ->
        IO.puts("Failed to fetch price/holdings: #{inspect(reason)}")
        state
    end
  end

  defp fetch_balance(state) do
    case ApiClient.get_balance() do
      {:ok, balance} ->
        %{state | balance: balance}

      {:error, reason} ->
        IO.puts("Failed to fetch balance: #{inspect(reason)}")
        state
    end
  end

  defp maybe_buy(state) do
    if state.buy_price < @buy_threshold and state.balance > state.buy_price do
      IO.puts("Buying shares")

      case ApiClient.buy_stock(@stock_article, 1) do
        {:ok, _} ->
          price =
            case ApiClient.get_stock_price(@stock_article) do
              {:ok, %{"buy_price" => buy}} -> buy
              _ -> state.buy_price
            end

          %{state | balance: state.balance - price, holdings: state.holdings + 1}

        {:error, {:bad_request, msg}} ->
          IO.puts("Buy failed: #{msg}")
          state

        {:error, reason} ->
          IO.puts("Buy failed: #{inspect(reason)}")
          state
      end
    else
      state
    end
  end

  defp maybe_sell(state) do
    if state.sell_price > @sell_threshold and state.holdings >= 1 do
      IO.puts("Selling shares")

      case ApiClient.sell_stock(@stock_article, 1) do
        {:ok, _} ->
          price =
            case ApiClient.get_stock_price(@stock_article) do
              {:ok, %{"sell_price" => sell}} -> sell
              _ -> state.sell_price
            end

          %{state | balance: state.balance + price, holdings: state.holdings - 1}

        {:error, {:bad_request, msg}} ->
          IO.puts("Sell failed: #{msg}")
          state

        {:error, reason} ->
          IO.puts("Sell failed: #{inspect(reason)}")
          state
      end
    else
      state
    end
  end
end
