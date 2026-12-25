defmodule Yecc.MixProject do
  use Mix.Project

  @version "0.1.0"

  def project do
    [
      app: :yecc,
      name: "Yecc",
      source_url: "https://github.com/fabsolute/yecc-elixir",
      version: @version,
      elixir: "~> 1.14",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      package: package(),
      description: description(),
      docs: docs()
    ]
  end

  def package() do
    [
      name: "yecc",
      files: ~w(lib .formatter.exs mix.exs README* LICENSE),
      licenses: ["Apache-2.0"],
      links: %{"GitHub" => "https://github.com/fabsolute/yecc-elixir"}
    ]
  end

  def docs() do
    [
      main: "Yecc",
      extras: ["README.md"],
      source_ref: "v#{@version}",
      source_url: "https://github.com/fabsolute/yecc-elixir"
    ]
  end

  def description() do
    "Yecc is an Elixir port of the Erlang LALR-1 parser generator :yecc."
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: []
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:ex_doc, "~> 0.40", only: :dev, runtime: false}
    ]
  end
end
