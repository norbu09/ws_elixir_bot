defmodule WsElixirBot.Application do
  use Application

  def start(_type, _args) do
    watched_tags =
      System.get_env("POLYMARKET_WATCHED_TAGS", "science,politics,crypto,sports")
      |> String.split(",", trim: true)

    bot_type = System.get_env("BOT_TYPE", "simple")

    children = [
      WsElixirBot.ApiClient,
      {WsElixirBot.ExternalApiClients.PolymarketClient, watched_tags: watched_tags},
      WsElixirBot.ExternalApiClients.TrendingClient,
      WsElixirBot.ExternalApiClients.WikipediaClient,
      bot_child(bot_type)
    ]

    opts = [strategy: :one_for_one, name: WsElixirBot.Supervisor]
    Supervisor.start_link(children, opts)
  end

  defp bot_child("polymorphic"), do: WsElixirBot.PolymorphicBot
  defp bot_child(_), do: WsElixirBot.Bot
end
