defmodule DockerElixir.MixProject do
  use Mix.Project

  @source_url "https://github.com/artyyykiwi/docker-elixer"
  @version "0.1.0"

  def project do
    [
      aliases: aliases(),
      app: :docker_elixir,
      deps: deps(),
      description: description(),
      dialyzer: [
        plt_add_apps: [:ex_unit],
        flags: [:error_handling, :extra_return, :missing_return]
      ],
      docs: docs(),
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      name: "DockerElixir",
      package: package(),
      source_url: @source_url,
      version: @version
    ]
  end

  def application do
    [extra_applications: [:crypto, :public_key, :ssl]]
  end

  def cli do
    [preferred_envs: [check: :test]]
  end

  defp aliases do
    [
      check: [
        "format --check-formatted",
        "compile --warnings-as-errors",
        "credo --strict",
        "test",
        "dialyzer",
        "docs --warnings-as-errors"
      ]
    ]
  end

  defp deps do
    [
      {:mint, "~> 1.12"},
      {:nimble_options, "~> 1.2"},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.40.5", only: [:dev, :test], runtime: false}
    ]
  end

  defp description do
    "A client for the Docker Engine API. Community project, not affiliated with Docker, Inc."
  end

  defp docs do
    [
      assets: %{"assets" => "assets"},
      extras: [
        "README.md",
        "guides/connecting.md",
        "guides/streaming.md",
        "guides/images.md",
        "CHANGELOG.md",
        "LICENSE"
      ],
      groups_for_extras: [Guides: ~r"^guides/"],
      groups_for_modules: [
        Resources: [
          DockerElixir.Container,
          DockerElixir.Distribution,
          DockerElixir.Exec,
          DockerElixir.Image,
          DockerElixir.Network,
          DockerElixir.Plugin,
          DockerElixir.Session,
          DockerElixir.System,
          DockerElixir.Volume
        ],
        Swarm: [
          DockerElixir.Node,
          DockerElixir.Secret,
          DockerElixir.Service,
          DockerElixir.Swarm,
          DockerElixir.SwarmConfig,
          DockerElixir.Task
        ],
        Errors: ~r/Error$/
      ],
      main: "readme",
      source_ref: "v#{@version}"
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp package do
    [
      files: ~w(.formatter.exs CHANGELOG.md LICENSE README.md guides lib mix.exs),
      licenses: ["Apache-2.0"],
      links: %{"Changelog" => "#{@source_url}/blob/main/CHANGELOG.md", "GitHub" => @source_url}
    ]
  end
end
