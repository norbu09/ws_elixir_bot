defmodule WsElixirBot.MixProject do
  use Mix.Project

  def project do
    [
      app: :ws_elixir_bot,
      version: "0.1.0",
      elixir: "~> 1.14",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {WsElixirBot.Application, []}
    ]
  end

  defp deps do
    [
      {:httpoison, "~> 2.0"},
      {:jason, "~> 1.4"},
      {:dotenv, "~> 3.1"}
    ]
  end
end
