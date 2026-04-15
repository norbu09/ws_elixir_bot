defmodule WsElixirBot.Notifications do
  use GenServer

  @sse_endpoint "api/v1/notification/sse"
  @refresh_interval 5_000

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  def init(_opts) do
    {:ok, %{notifications: [], connected: false}}
  end

  def handle_info(:connect, state) do
    host = Application.get_env(:ws_elixir_bot, :host, "https://wikistocks.pires.gg/")

    case HTTPoison.get(host <> @sse_endpoint, [], recv_timeout: 30_000, stream_to: self()) do
      {:ok, _} ->
        {:noreply, %{state | connected: true}}

      {:error, _} ->
        Process.send_after(self(), :connect, @refresh_interval)
        {:noreply, state}
    end
  end

  def handle_info(%HTTPoison.AsyncStatus{}, state) do
    {:noreply, state}
  end

  def handle_info(%HTTPoison.AsyncHeaders{}, state) do
    {:noreply, state}
  end

  def handle_info(%HTTPoison.AsyncChunk{chunk: chunk}, state) do
    notification = parse_sse_data(chunk)

    if notification do
      IO.puts("Notification: #{inspect(notification)}")
      {:noreply, %{state | notifications: [notification | state.notifications]}}
    else
      {:noreply, state}
    end
  end

  def handle_info(%HTTPoison.AsyncEnd{}, state) do
    Process.send_after(self(), :connect, @refresh_interval)
    {:noreply, %{state | connected: false}}
  end

  defp parse_sse_data("data:0:\n\n"), do: nil

  defp parse_sse_data(chunk) do
    case Regex.run(~r/data:\d+:(.+)\n\n/s, chunk) do
      [_, json_str] ->
        Jason.decode(json_str)

      _ ->
        nil
    end
  end
end
