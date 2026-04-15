defmodule WsElixirBot.ExternalApiClients.PolymarketClient do
  use GenServer
  alias WsElixirBot.ExternalApiClients.PolymarketClient

  @base_url "https://gamma-api.polymarket.com"

  defstruct [
    :trending_markets,
    :watched_tags,
    :last_fetch,
    :cache_ttl
  ]

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  def init(opts) do
    watched_tags = opts[:watched_tags] || ["science", "politics", "crypto", "sports"]
    cache_ttl = opts[:cache_ttl] || 30_000

    state = %PolymarketClient{
      trending_markets: [],
      watched_tags: watched_tags,
      last_fetch: nil,
      cache_ttl: cache_ttl
    }

    Process.send_after(self(), :fetch_trending, 0)
    {:ok, state}
  end

  def get_trending_markets() do
    GenServer.call(__MODULE__, :get_trending_markets)
  end

  def get_market(market_id) do
    GenServer.call(__MODULE__, {:get_market, market_id})
  end

  def get_markets_by_tag(tag) do
    GenServer.call(__MODULE__, {:get_markets_by_tag, tag})
  end

  def get_price_history(token_id, days \\ 30) do
    GenServer.call(__MODULE__, {:get_price_history, token_id, days})
  end

  def handle_info(:fetch_trending, state) do
    markets = fetch_trending_markets(state.watched_tags, state.cache_ttl)
    new_state = %{state | trending_markets: markets, last_fetch: DateTime.utc_now()}
    Process.send_after(self(), :fetch_trending, state.cache_ttl)
    {:noreply, new_state}
  end

  def handle_call(:get_trending_markets, _from, state) do
    should_refetch =
      is_nil(state.last_fetch) ||
        DateTime.diff(DateTime.utc_now(), state.last_fetch, :millisecond) > state.cache_ttl

    markets =
      if should_refetch do
        fetch_trending_markets(state.watched_tags, state.cache_ttl)
      else
        state.trending_markets
      end

    {:reply, {:ok, markets}, %{state | trending_markets: markets, last_fetch: DateTime.utc_now()}}
  end

  def handle_call({:get_market, market_id}, _from, state) do
    url = "#{@base_url}/markets/#{market_id}"

    case HTTPoison.get(url, [{"Accept", "application/json"}]) do
      {:ok, %HTTPoison.Response{status_code: 200, body: body}} ->
        market = Jason.decode!(body)
        {:reply, {:ok, market}, state}

      {:ok, %HTTPoison.Response{status_code: 404}} ->
        {:reply, {:error, :not_found}, state}

      {:error, error} ->
        {:reply, {:error, error}, state}
    end
  end

  def handle_call({:get_markets_by_tag, tag}, _from, state) do
    url = "#{@base_url}/markets?tag_id[]=#{tag}&limit=50&closed=false"

    case HTTPoison.get(url, [{"Accept", "application/json"}]) do
      {:ok, %HTTPoison.Response{status_code: 200, body: body}} ->
        markets = Jason.decode!(body)
        {:reply, {:ok, markets}, state}

      {:error, error} ->
        {:reply, {:error, error}, state}
    end
  end

  def handle_call({:get_price_history, token_id, days}, _from, state) do
    url = "https://clob.polymarket.com/prices-history?market=#{token_id}&interval=1d&days=#{days}"

    case HTTPoison.get(url, [{"Accept", "application/json"}]) do
      {:ok, %HTTPoison.Response{status_code: 200, body: body}} ->
        history = Jason.decode!(body)
        {:reply, {:ok, history}, state}

      {:error, error} ->
        {:reply, {:error, error}, state}
    end
  end

  defp fetch_trending_markets(watched_tags, _ttl) do
    all_markets = []

    markets =
      Enum.reduce(watched_tags, all_markets, fn tag, acc ->
        url =
          "#{@base_url}/markets?tag_id[]=#{tag}&limit=20&closed=false&order=volume_num&ascending=false"

        case HTTPoison.get(url, [{"Accept", "application/json"}], recv_timeout: 10_000) do
          {:ok, %HTTPoison.Response{status_code: 200, body: body}} ->
            parsed = Jason.decode!(body)
            markets_list = if is_map(parsed), do: Map.get(parsed, "markets", []), else: parsed
            acc ++ markets_list

          _ ->
            acc
        end
      end)

    Enum.filter(markets, fn m ->
      volume = m["volumeNum"] || 0
      volume > 10_000
    end)
  end
end
