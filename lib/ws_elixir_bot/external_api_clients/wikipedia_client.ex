defmodule WsElixirBot.ExternalApiClients.WikipediaClient do
  use GenServer
  alias WsElixirBot.ExternalApiClients.WikipediaClient

  @base_url "https://wikimedia.org/api/rest_v1/metrics"

  defstruct [
    :page_views_cache,
    :cache_ttl
  ]

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  def init(opts) do
    cache_ttl = opts[:cache_ttl] || 60_000

    state = %WikipediaClient{
      page_views_cache: %{},
      cache_ttl: cache_ttl
    }

    {:ok, state}
  end

  def get_page_views(page, project \\ "en.wikipedia.org", days \\ 7) do
    GenServer.call(__MODULE__, {:get_page_views, page, project, days})
  end

  def get_daily_views(page, start_date, end_date, project \\ "en.wikipedia.org") do
    GenServer.call(__MODULE__, {:get_daily_views, page, start_date, end_date, project})
  end

  def calculate_velocity(page_views) do
    GenServer.call(__MODULE__, {:calculate_velocity, page_views})
  end

  def handle_call({:get_page_views, page, project, days}, _from, state) do
    end_date = Date.utc_today()
    start_date = Date.add(end_date, -days)
    result = fetch_page_views(page, project, start_date, end_date)

    new_cache =
      Map.put(state.page_views_cache, {page, project, days}, {result, DateTime.utc_now()})

    {:reply, result, %{state | page_views_cache: new_cache}}
  end

  def handle_call({:get_daily_views, page, start_date, end_date, project}, _from, state) do
    result = fetch_page_views(page, project, start_date, end_date)
    {:reply, result, state}
  end

  def handle_call({:calculate_velocity, page_views}, _from, state) do
    velocity = compute_velocity(page_views)
    {:reply, velocity, state}
  end

  defp fetch_page_views(page, project, start_date, end_date) do
    start_str = format_date(start_date)
    end_str = format_date(end_date)

    encoded_page = URI.encode(page)

    url =
      "#{@base_url}/pageviews/per-article/#{project}/all-access/all-agents/#{encoded_page}/daily/#{start_str}/#{end_str}"

    headers = [
      {"Accept", "application/json"},
      {"User-Agent", "WikistocksTradingBot/1.0 (Elixir)"}
    ]

    case HTTPoison.get(url, headers, recv_timeout: 10_000) do
      {:ok, %HTTPoison.Response{status_code: 200, body: body}} ->
        parsed = Jason.decode!(body)
        views = parse_views_from_response(parsed)
        {:ok, views}

      {:ok, %HTTPoison.Response{status_code: 404}} ->
        {:error, :page_not_found}

      {:error, error} ->
        {:error, error}
    end
  end

  defp parse_views_from_response(%{"items" => items}) do
    Enum.map(items, fn item ->
      %{
        date: item["timestamp"],
        views: item["views"]
      }
    end)
  rescue
    _ -> []
  end

  defp parse_views_from_response(_), do: []

  defp compute_velocity([]), do: 0.0
  defp compute_velocity(views) when length(views) < 2, do: 0.0

  defp compute_velocity(views) do
    recent = Enum.take(views, 3)
    older = Enum.take(views, 14) |> Enum.drop(3)

    recent_avg = average_views(recent)
    older_avg = average_views(older)

    if older_avg > 0 do
      (recent_avg - older_avg) / older_avg
    else
      0.0
    end
  end

  defp average_views([]), do: 0

  defp average_views(views) do
    total = Enum.reduce(views, 0, fn v, acc -> acc + (v["views"] || v[:views] || 0) end)
    total / length(views)
  end

  defp format_date(date) do
    date
    |> Date.to_string()
    |> String.replace("-", "")
    |> then(&"#{&1}00")
  end
end
