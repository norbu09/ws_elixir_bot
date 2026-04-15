defmodule WsElixirBot.ExternalApiClients.TrendingClient do
  use GenServer
  alias WsElixirBot.ExternalApiClients.TrendingClient

  @coin_gecko_url "https://api.coingecko.com/api/v3"
  @trending_coins_url "#{@coin_gecko_url}/search/trending"

  defstruct [:trending_entities, :last_fetch, :cache_ttl]

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  def init(opts) do
    cache_ttl = opts[:cache_ttl] || 60_000

    state = %TrendingClient{
      trending_entities: [],
      last_fetch: nil,
      cache_ttl: cache_ttl
    }

    Process.send_after(self(), :fetch_trending, 0)
    {:ok, state}
  end

  def get_trending() do
    GenServer.call(__MODULE__, :get_trending)
  end

  def handle_info(:fetch_trending, state) do
    entities = fetch_coingecko_trending()
    new_state = %{state | trending_entities: entities, last_fetch: DateTime.utc_now()}
    Process.send_after(self(), :fetch_trending, state.cache_ttl)
    {:noreply, new_state}
  end

  def handle_call(:get_trending, _from, state) do
    should_refetch =
      is_nil(state.last_fetch) ||
        DateTime.diff(DateTime.utc_now(), state.last_fetch, :millisecond) > state.cache_ttl

    entities =
      if should_refetch do
        fetch_coingecko_trending()
      else
        state.trending_entities
      end

    {:reply, {:ok, entities},
     %{state | trending_entities: entities, last_fetch: DateTime.utc_now()}}
  end

  defp fetch_coingecko_trending() do
    case HTTPoison.get(@trending_coins_url, [{"Accept", "application/json"}],
           recv_timeout: 10_000
         ) do
      {:ok, %HTTPoison.Response{status_code: 200, body: body}} ->
        parsed = Jason.decode!(body)
        coins = parsed["coins"] || []

        Enum.map(coins, fn coin ->
          item = coin["item"] || %{}

          %{
            name: item["name"] || "",
            symbol: String.upcase(item["symbol"] || ""),
            article: normalize_to_article(item["name"] || ""),
            score: 0.8,
            source: "coingecko",
            market_cap_rank: item["market_cap_rank"] || 9999
          }
        end)
        |> Enum.filter(fn e -> e.market_cap_rank < 100 end)
        |> Enum.take(30)

      _ ->
        []
    end
  rescue
    _ -> []
  end

  defp normalize_to_article(name) do
    name
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9\s]/, " ")
    |> String.split(~r/\s+/, trim: true)
    |> Enum.join("_")
  end
end
