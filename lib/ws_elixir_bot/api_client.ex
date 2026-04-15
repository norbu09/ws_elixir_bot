defmodule WsElixirBot.ApiClient do
  use GenServer
  alias WsElixirBot.ApiClient

  @host "https://wikistocks.pires.gg/"
  @rate_limit 150
  @rate_window 60_000
  @min_delay_ms 350

  defstruct [:csrf_token, :auth_token, :host, :last_request_time, :request_timestamps]

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  def init(_opts) do
    state = %ApiClient{
      host: Application.get_env(:ws_elixir_bot, :host, @host),
      last_request_time: 0,
      request_timestamps: []
    }

    {:ok, state}
  end

  def request_csrf_token() do
    GenServer.call(__MODULE__, :request_csrf_token)
  end

  def login(username, password) do
    GenServer.call(__MODULE__, {:login, username, password})
  end

  def get_balance() do
    GenServer.call(__MODULE__, :get_balance, 30_000)
  end

  def get_stock_price(stock_article) do
    GenServer.call(__MODULE__, {:get_stock_price, stock_article}, 30_000)
  end

  def get_stock_details(stock_article, params \\ []) do
    GenServer.call(__MODULE__, {:get_stock_details, stock_article, params}, 30_000)
  end

  def buy_stock(stock_article, quantity) do
    GenServer.call(__MODULE__, {:buy_stock, stock_article, quantity}, 30_000)
  end

  def sell_stock(stock_article, quantity) do
    GenServer.call(__MODULE__, {:sell_stock, stock_article, quantity}, 30_000)
  end

  def list_stocks(cursor \\ nil, search \\ nil) do
    GenServer.call(__MODULE__, {:list_stocks, cursor, search}, 30_000)
  end

  def find_stock(article) do
    GenServer.call(__MODULE__, {:find_stock, article}, 30_000)
  end

  def set_auth_token(token) do
    GenServer.cast(__MODULE__, {:set_auth_token, token})
  end

  def get_rate_limit_status() do
    GenServer.call(__MODULE__, :get_rate_limit_status)
  end

  def handle_call(:request_csrf_token, _from, state) do
    url = state.host <> "sanctum/csrf-cookie"

    case HTTPoison.get(url) do
      {:ok, %HTTPoison.Response{headers: headers}} ->
        csrf_token = extract_csrf_token(headers)
        new_state = %{state | csrf_token: csrf_token}
        {:reply, {:ok, csrf_token}, new_state}

      {:error, error} ->
        {:reply, {:error, error}, state}
    end
  end

  def handle_call({:login, username, password}, _from, state) do
    url = state.host <> "api/v1/login"
    body = %{name: username, password: password, device_name: "ws_elixir_bot"}

    state = enforce_rate_limit(state)

    case make_request(:post, url, state, body) do
      {:ok, response, new_state} ->
        case response do
          %{status_code: 200, body: %{"success" => true, "token" => token}} ->
            {:reply, {:ok, token}, %{new_state | auth_token: token}}

          %{status_code: 200, body: %{"token" => token}} ->
            {:reply, {:ok, token}, %{new_state | auth_token: token}}

          %{status_code: 422, body: %{"message" => msg}} ->
            {:reply, {:error, {:login_failed, msg}}, new_state}

          %{status_code: status} ->
            {:reply, {:error, {:unexpected_status, status}}, new_state}
        end

      {:error, error, new_state} ->
        {:reply, {:error, error}, new_state}
    end
  end

  def handle_call(:get_balance, from, state) do
    url = state.host <> "api/v1/balance"

    case throttled_request(:get, url, state, nil) do
      {:ok, %{status_code: 200, body: %{"balance" => balance}}, new_state} ->
        {:reply, {:ok, balance}, new_state}

      {:rate_limited, retry_after, new_state} ->
        Process.sleep(retry_after * 1000)
        handle_call(:get_balance, from, new_state)

      {:error, error, new_state} ->
        {:reply, {:error, error}, new_state}
    end
  end

  def handle_call({:get_stock_price, stock_article}, from, state) do
    url = state.host <> "api/v1/stock/#{stock_article}/price"

    case throttled_request(:get, url, state, nil) do
      {:ok, %{status_code: 200, body: body}, new_state} ->
        {:reply, {:ok, body}, new_state}

      {:ok, %{status_code: 404}, new_state} ->
        {:reply, {:error, :not_found}, new_state}

      {:rate_limited, retry_after, new_state} ->
        Process.sleep(retry_after * 1000)
        handle_call({:get_stock_price, stock_article}, from, new_state)

      {:error, error, new_state} ->
        {:reply, {:error, error}, new_state}
    end
  end

  def handle_call({:get_stock_details, stock_article, params}, from, state) do
    url =
      case params do
        [] -> state.host <> "api/v1/stock/#{stock_article}"
        _ -> state.host <> "api/v1/stock/#{stock_article}?with=#{Enum.join(params, ",")}"
      end

    case throttled_request(:get, url, state, nil) do
      {:ok, %{status_code: 200, body: body}, new_state} ->
        {:reply, {:ok, body}, new_state}

      {:ok, %{status_code: 404}, new_state} ->
        {:reply, {:error, :not_found}, new_state}

      {:rate_limited, retry_after, new_state} ->
        Process.sleep(retry_after * 1000)
        handle_call({:get_stock_details, stock_article, params}, from, new_state)

      {:error, error, new_state} ->
        {:reply, {:error, error}, new_state}
    end
  end

  def handle_call({:buy_stock, stock_article, quantity}, from, state) do
    url = state.host <> "api/v1/stock/#{stock_article}/buy"
    body = %{quantity: quantity}

    case throttled_request(:post, url, state, body) do
      {:ok, response, new_state} ->
        case response do
          %{status_code: 200, body: body} ->
            {:reply, {:ok, body}, new_state}

          %{status_code: 400, body: %{"message" => msg}} ->
            {:reply, {:error, {:bad_request, msg}}, new_state}

          %{status_code: 403} ->
            {:reply, {:error, :unauthenticated}, new_state}
        end

      {:rate_limited, retry_after, new_state} ->
        Process.sleep(retry_after * 1000)
        handle_call({:buy_stock, stock_article, quantity}, from, new_state)

      {:error, error, new_state} ->
        {:reply, {:error, error}, new_state}
    end
  end

  def handle_call({:sell_stock, stock_article, quantity}, from, state) do
    url = state.host <> "api/v1/stock/#{stock_article}/sell"
    body = %{quantity: quantity}

    case throttled_request(:post, url, state, body) do
      {:ok, response, new_state} ->
        case response do
          %{status_code: 200, body: body} ->
            {:reply, {:ok, body}, new_state}

          %{status_code: 400, body: %{"message" => msg}} ->
            {:reply, {:error, {:bad_request, msg}}, new_state}

          %{status_code: 403} ->
            {:reply, {:error, :unauthenticated}, new_state}
        end

      {:rate_limited, retry_after, new_state} ->
        Process.sleep(retry_after * 1000)
        handle_call({:sell_stock, stock_article, quantity}, from, new_state)

      {:error, error, new_state} ->
        {:reply, {:error, error}, new_state}
    end
  end

  def handle_call({:list_stocks, cursor, search}, from, state) do
    url =
      ["api/v1/stock"]
      |> then(fn base ->
        params = []
        params = if cursor, do: [{"cursor", cursor} | params], else: params
        params = if search, do: [{"search", search} | params], else: params

        if params == [],
          do: base,
          else: base ++ ["?"] ++ Enum.map(params, fn {k, v} -> "#{k}=#{v}" end)
      end)
      |> Enum.join("")

    case throttled_request(:get, state.host <> url, state, nil) do
      {:ok, %{status_code: 200, body: body}, new_state} ->
        {:reply, {:ok, body}, new_state}

      {:rate_limited, retry_after, new_state} ->
        Process.sleep(retry_after * 1000)
        handle_call({:list_stocks, cursor, search}, from, new_state)

      {:error, error, new_state} ->
        {:reply, {:error, error}, new_state}
    end
  end

  def handle_call({:find_stock, article}, from, state) do
    url = "api/v1/stock/#{article}"

    case throttled_request(:get, state.host <> url, state, nil) do
      {:ok, %{status_code: 200, body: body}, new_state} ->
        {:reply, {:ok, body}, new_state}

      {:ok, %{status_code: 404}, new_state} ->
        {:reply, {:error, :not_found}, new_state}

      {:rate_limited, retry_after, new_state} ->
        Process.sleep(retry_after * 1000)
        handle_call({:find_stock, article}, from, new_state)

      {:error, error, new_state} ->
        {:reply, {:error, error}, new_state}
    end
  end

  def handle_call(:get_rate_limit_status, _from, state) do
    now = now_ms()
    cutoff = now - @rate_window
    recent = Enum.filter(state.request_timestamps, &(&1 > cutoff))
    remaining = @rate_limit - length(recent)

    {:reply, %{used: length(recent), limit: @rate_limit, remaining: max(remaining, 0)}, state}
  end

  def handle_cast({:set_auth_token, token}, state) do
    {:noreply, %{state | auth_token: token}}
  end

  defp throttled_request(method, url, state, body) do
    state = enforce_rate_limit(state)

    case make_request(method, url, state, body) do
      {:ok, %{status_code: 429, headers: headers}, new_state} ->
        retry_after = get_retry_after(headers)
        log("Rate limited by server, waiting #{retry_after}s...")
        {:rate_limited, retry_after, new_state}

      {:ok, %{status_code: 429}, new_state} ->
        {:rate_limited, 32, new_state}

      {:ok, resp, new_state} ->
        {:ok, resp, new_state}

      {:error, error, new_state} ->
        {:error, error, new_state}
    end
  end

  defp enforce_rate_limit(state) do
    now = now_ms()

    recent = Enum.filter(state.request_timestamps, &(&1 > now - @rate_window))

    if length(recent) >= @rate_limit do
      oldest = Enum.min(recent)
      wait_time = max(0, @rate_window - (now - oldest)) + 100
      log("Client rate limit reached, waiting #{wait_time}ms...")
      Process.sleep(wait_time)
      %{state | last_request_time: now_ms()}
    else
      elapsed = now - state.last_request_time

      if elapsed < @min_delay_ms do
        Process.sleep(@min_delay_ms - elapsed)
      end

      %{state | last_request_time: now_ms()}
    end
  end

  defp make_request(method, url, state, body) do
    now = now_ms()
    timestamps = [now | state.request_timestamps]
    trimmed = Enum.filter(timestamps, &(&1 > now - @rate_window))

    headers = [
      {"Accept", "application/json"},
      {"Content-Type", "application/json"},
      {"X-XSRF-TOKEN", state.csrf_token}
    ]

    headers =
      if state.auth_token do
        [{"Authorization", "Bearer #{state.auth_token}"} | headers]
      else
        headers
      end

    result =
      case body do
        nil -> HTTPoison.request(method, url, "", headers)
        _ -> HTTPoison.request(method, url, Jason.encode!(body), headers)
      end

    final_state = %{state | request_timestamps: trimmed}

    case result do
      {:ok, %HTTPoison.Response{} = response} ->
        decoded_body =
          case Jason.decode(response.body) do
            {:ok, map} -> map
            _ -> response.body
          end

        {:ok, %{response | body: decoded_body}, final_state}

      error ->
        {:error, error, final_state}
    end
  end

  defp get_retry_after(headers) do
    case List.keyfind(headers, "Retry-After", 0) do
      {"Retry-After", value} ->
        case Integer.parse(value) do
          {secs, _} -> secs
          _ -> 32
        end

      _ ->
        32
    end
  end

  defp now_ms do
    :erlang.system_time(:millisecond)
  end

  defp log(msg) do
    timestamp = :erlang.localtime()
    {{y, m, d}, {h, mi, s}} = timestamp
    pad = fn n -> if n < 10, do: "0#{n}", else: "#{n}" end
    ts = "#{y}-#{pad.(m)}-#{pad.(d)} #{pad.(h)}:#{pad.(mi)}:#{pad.(s)}"
    IO.puts("[#{ts}] ⚠️  #{msg}")
  end

  defp extract_csrf_token(headers) do
    Enum.find_value(headers, fn
      {"set-cookie", value} ->
        case Regex.run(~r/XSRF-TOKEN=([^;,]+)/, value) do
          [_, token] -> token
          _ -> nil
        end

      _ ->
        nil
    end)
  end
end
