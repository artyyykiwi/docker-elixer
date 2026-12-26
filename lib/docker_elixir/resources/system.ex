defmodule DockerElixir.System do
  @moduledoc """
  Information about the daemon, its events and its disk usage.
  """

  alias DockerElixir.Client
  alias DockerElixir.Options
  alias DockerElixir.Request
  alias DockerElixir.Result

  @ping_headers ["Api-Version", "Builder-Version", "Docker-Experimental", "Swarm"]

  @doc """
  Checks that the daemon answers.

  Returns the headers that describe the daemon: `"Api-Version"` (the highest version it supports), `"Builder-Version"`,
  `"Docker-Experimental"` and `"Swarm"`. Headers that the daemon does not send are left out.

  ## Examples

      {:ok, %{"Api-Version" => version}} = DockerElixir.System.ping(client)

  """
  @doc since: "0.1.0"
  @spec ping(Client.t()) :: {:ok, %{String.t() => String.t()}} | {:error, DockerElixir.error()}
  def ping(%Client{} = client) do
    request = Request.new(client, :get, ["_ping"])

    with {:ok, headers} <- Request.run_headers(request) do
      {:ok,
       for(
         name <- @ping_headers,
         value = headers[String.downcase(name)],
         into: %{},
         do: {name, value}
       )}
    end
  end

  @doc "Same as `ping/1`, but raises on error."
  @doc since: "0.1.0"
  @spec ping!(Client.t()) :: %{String.t() => String.t()}
  def ping!(client), do: client |> ping() |> Result.unwrap!()

  @doc """
  Returns the versions of the daemon and its components.

  ## Examples

      {:ok, %{"Version" => version}} = DockerElixir.System.version(client)

  """
  @doc since: "0.1.0"
  @spec version(Client.t()) :: {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def version(%Client{} = client) do
    client |> Request.new(:get, ["version"]) |> Request.run_json()
  end

  @doc "Same as `version/1`, but raises on error."
  @doc since: "0.1.0"
  @spec version!(Client.t()) :: DockerElixir.json()
  def version!(client), do: client |> version() |> Result.unwrap!()

  @doc """
  Returns system-wide information, such as the number of containers, the storage driver and the available memory.

  ## Examples

      {:ok, %{"NCPU" => cpus, "MemTotal" => bytes}} = DockerElixir.System.info(client)

  """
  @doc since: "0.1.0"
  @spec info(Client.t()) :: {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def info(%Client{} = client) do
    client |> Request.new(:get, ["info"]) |> Request.run_json()
  end

  @doc "Same as `info/1`, but raises on error."
  @doc since: "0.1.0"
  @spec info!(Client.t()) :: DockerElixir.json()
  def info!(client), do: client |> info() |> Result.unwrap!()

  @doc """
  Checks registry credentials.

  Returns a map with `"Status"` and, if the registry issues one, an `"IdentityToken"` to use instead of the password.
  The map is empty when the registry accepts the credentials without comment. Wrong credentials give a
  `DockerElixir.APIError`.

  Nothing is stored. Pass the credentials to each call that needs them, such as `DockerElixir.Image.pull/3`.

  ## Examples

      auth = %{"username" => "jane", "password" => password, "serveraddress" => "registry.example.com"}
      {:ok, _status} = DockerElixir.System.auth(client, auth)

  """
  @doc since: "0.1.0"
  @spec auth(Client.t(), DockerElixir.auth()) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def auth(%Client{} = client, %{} = auth) do
    request = client |> Request.new(:post, ["auth"]) |> Request.put_json(auth)
    with {:ok, body} <- Request.run_json(request), do: {:ok, body || %{}}
  end

  @doc "Same as `auth/2`, but raises on error."
  @doc since: "0.1.0"
  @spec auth!(Client.t(), DockerElixir.auth()) :: DockerElixir.json()
  def auth!(client, auth), do: client |> auth(auth) |> Result.unwrap!()

  @data_usage_schema NimbleOptions.new!(
                       types: [
                         type: {:list, {:in, [:build_cache, :container, :image, :volume]}},
                         doc:
                           "Only compute the usage of these kinds of objects. The default is all of them."
                       ],
                       verbose: [
                         type: :boolean,
                         doc:
                           "Include every image, container, volume and cache record. Needs API 1.52."
                       ]
                     )

  @doc """
  Returns how much disk space Docker uses.

  This can take long on a machine with many images or volumes. Limiting `:types` helps.

  The shape of the response depends on the API version. It has `"ImageUsage"`, `"ContainerUsage"`, `"VolumeUsage"` and
  `"BuildCacheUsage"` from API 1.52 on, and `"LayersSize"`, `"Images"`, `"Containers"`, `"Volumes"` and `"BuildCache"`
  before that.

  ## Options

  #{NimbleOptions.docs(@data_usage_schema)}

  ## Examples

      {:ok, usage} = DockerElixir.System.data_usage(client, types: [:volume])

  """
  @doc since: "0.1.0"
  @spec data_usage(Client.t(), keyword) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def data_usage(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @data_usage_schema)

    types =
      for type <- opts[:types] || [], do: type |> Atom.to_string() |> String.replace("_", "-")

    client
    |> Request.new(:get, ["system", "df"])
    |> Request.put_query(type: types, verbose: opts[:verbose])
    |> Request.require_version(opts[:verbose], {1, 52}, "the :verbose option")
    |> Request.run_json()
  end

  @doc "Same as `data_usage/2`, but raises on error."
  @doc since: "0.1.0"
  @spec data_usage!(Client.t(), keyword) :: DockerElixir.json()
  def data_usage!(client, opts \\ []), do: client |> data_usage(opts) |> Result.unwrap!()

  @stream_events_schema NimbleOptions.new!(
                          filters:
                            Options.filters(
                              ~S(Only return matching events, such as `[type: "container", event: ["die", "oom"]]`.)
                            ),
                          since: Options.timestamp("Return past events since this time first."),
                          until: Options.timestamp("End the stream at this time.")
                        )

  @doc """
  Streams events from the daemon, such as containers starting and images being pulled.

  **The stream never ends** unless `:until` is given, and blocks while nothing happens. Enumerate it in a process of its
  own.

  The connection opens when the stream is enumerated, and events before that are missed unless `:since` is given. The
  stream raises `DockerElixir.APIError` or `DockerElixir.TransportError` on failure.

  ## Options

  #{NimbleOptions.docs(@stream_events_schema)}

  ## Examples

      client
      |> DockerElixir.System.stream_events!(filters: [type: "container", event: "die"])
      |> Enum.each(fn %{"Actor" => %{"Attributes" => attributes}} ->
        IO.puts("\#{attributes["name"]} exited with code \#{attributes["exitCode"]}")
      end)

  """
  @doc since: "0.1.0"
  @spec stream_events!(Client.t(), keyword) :: Enumerable.t(DockerElixir.json())
  def stream_events!(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @stream_events_schema)

    client
    |> Request.new(:get, ["events"])
    |> Request.put_query(since: opts[:since], until: opts[:until])
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.put_receive_timeout(:infinity)
    |> Request.stream!(:json_lines)
  end
end
