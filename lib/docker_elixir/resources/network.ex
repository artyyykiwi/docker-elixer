defmodule DockerElixir.Network do
  @moduledoc """
  Create networks and connect containers to them.

  Containers on the same user-defined network reach each other by name.

      {:ok, _network} = DockerElixir.Network.create(client, %{"Name" => "backend"})
      :ok = DockerElixir.Network.connect(client, "backend", "db")
  """

  import Kernel, except: [inspect: 2]

  alias DockerElixir.Client
  alias DockerElixir.Options
  alias DockerElixir.Request
  alias DockerElixir.Result

  @list_schema NimbleOptions.new!(
                 filters:
                   Options.filters(
                     "Only return matching networks, such as `[driver: \"bridge\"]`."
                   )
               )

  @doc """
  Lists networks.

  The entries do not say which containers are connected, see `inspect/3` for that.

  ## Options

  #{NimbleOptions.docs(@list_schema)}

  ## Examples

      {:ok, networks} = DockerElixir.Network.list(client, filters: [name: "backend"])

  """
  @doc since: "0.1.0"
  @spec list(Client.t(), keyword) ::
          {:ok, [DockerElixir.json()]} | {:error, DockerElixir.error()}
  def list(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @list_schema)

    client
    |> Request.new(:get, ["networks"])
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.run_list()
  end

  @doc "Same as `list/2`, but raises on error."
  @doc since: "0.1.0"
  @spec list!(Client.t(), keyword) :: [DockerElixir.json()]
  def list!(client, opts \\ []), do: client |> list(opts) |> Result.unwrap!()

  @inspect_schema NimbleOptions.new!(
                    scope: [
                      type: {:in, [:global, :local, :swarm]},
                      doc: "Only look for networks with this scope."
                    ],
                    verbose: [
                      type: :boolean,
                      doc: "Include details about services and peers, for troubleshooting."
                    ]
                  )

  @doc """
  Returns everything the daemon knows about a network, including the connected containers.

  ## Options

  #{NimbleOptions.docs(@inspect_schema)}

  ## Examples

      {:ok, %{"Containers" => containers}} = DockerElixir.Network.inspect(client, "backend")

  """
  @doc since: "0.1.0"
  @spec inspect(Client.t(), String.t(), keyword) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def inspect(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @inspect_schema)

    client
    |> Request.new(:get, ["networks", id])
    |> Request.put_query(scope: opts[:scope], verbose: opts[:verbose])
    |> Request.run_json()
  end

  @doc "Same as `inspect/3`, but raises on error."
  @doc since: "0.1.0"
  @spec inspect!(Client.t(), String.t(), keyword) :: DockerElixir.json()
  def inspect!(client, id, opts \\ []), do: client |> inspect(id, opts) |> Result.unwrap!()

  @doc """
  Deletes a network.

  Returns an error with the reason `:forbidden` if containers are connected to it, or if it is one of
  the networks that Docker creates by itself.

  ## Examples

      :ok = DockerElixir.Network.delete(client, "backend")

  """
  @doc since: "0.1.0"
  @spec delete(Client.t(), String.t()) :: :ok | {:error, DockerElixir.error()}
  def delete(%Client{} = client, id) when is_binary(id) do
    client |> Request.new(:delete, ["networks", id]) |> Request.run()
  end

  @doc "Same as `delete/2`, but raises on error."
  @doc since: "0.1.0"
  @spec delete!(Client.t(), String.t()) :: :ok
  def delete!(client, id), do: client |> delete(id) |> Result.unwrap!()

  @doc """
  Creates a network.

  `config` is the request body from the API reference. `"Name"` is required. The driver is `bridge`
  unless `"Driver"` says otherwise.

  Returns a map with the `"Id"` and a `"Warning"`.

  ## Examples

      config = %{
        "Name" => "backend",
        "Internal" => true,
        "IPAM" => %{"Config" => [%{"Subnet" => "172.28.0.0/16"}]}
      }

      {:ok, %{"Id" => id}} = DockerElixir.Network.create(client, config)

  """
  @doc since: "0.1.0"
  @spec create(Client.t(), DockerElixir.json()) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def create(%Client{} = client, %{} = config) do
    client
    |> Request.new(:post, ["networks", "create"])
    |> Request.put_json(config)
    |> Request.run_json()
  end

  @doc "Same as `create/2`, but raises on error."
  @doc since: "0.1.0"
  @spec create!(Client.t(), DockerElixir.json()) :: DockerElixir.json()
  def create!(client, config), do: client |> create(config) |> Result.unwrap!()

  @connect_schema NimbleOptions.new!(
                    endpoint_config: [
                      type: {:map, :string, :any},
                      type_doc: "`t:DockerElixir.json/0`",
                      doc: """
                      Settings of the connection in the format of the API reference, such as \
                      `%{"Aliases" => ["database"]}`.
                      """
                    ]
                  )

  @doc """
  Connects a container to a network.

  The container may be running.

  ## Options

  #{NimbleOptions.docs(@connect_schema)}

  ## Examples

      :ok =
        DockerElixir.Network.connect(client, "backend", "db",
          endpoint_config: %{"Aliases" => ["database"]}
        )

  """
  @doc since: "0.1.0"
  @spec connect(Client.t(), String.t(), String.t(), keyword) ::
          :ok | {:error, DockerElixir.error()}
  def connect(%Client{} = client, id, container, opts \\ [])
      when is_binary(id) and is_binary(container) do
    opts = NimbleOptions.validate!(opts, @connect_schema)
    body = %{"Container" => container, "EndpointConfig" => opts[:endpoint_config] || %{}}

    client
    |> Request.new(:post, ["networks", id, "connect"])
    |> Request.put_json(body)
    |> Request.run()
  end

  @doc "Same as `connect/4`, but raises on error."
  @doc since: "0.1.0"
  @spec connect!(Client.t(), String.t(), String.t(), keyword) :: :ok
  def connect!(client, id, container, opts \\ []) do
    client |> connect(id, container, opts) |> Result.unwrap!()
  end

  @disconnect_schema NimbleOptions.new!(
                       force: [
                         type: :boolean,
                         default: false,
                         doc:
                           "Disconnect even if the container does not exist or is not reachable."
                       ]
                     )

  @doc """
  Disconnects a container from a network.

  ## Options

  #{NimbleOptions.docs(@disconnect_schema)}

  ## Examples

      :ok = DockerElixir.Network.disconnect(client, "backend", "db")

  """
  @doc since: "0.1.0"
  @spec disconnect(Client.t(), String.t(), String.t(), keyword) ::
          :ok | {:error, DockerElixir.error()}
  def disconnect(%Client{} = client, id, container, opts \\ [])
      when is_binary(id) and is_binary(container) do
    opts = NimbleOptions.validate!(opts, @disconnect_schema)

    client
    |> Request.new(:post, ["networks", id, "disconnect"])
    |> Request.put_json(%{"Container" => container, "Force" => opts[:force]})
    |> Request.run()
  end

  @doc "Same as `disconnect/4`, but raises on error."
  @doc since: "0.1.0"
  @spec disconnect!(Client.t(), String.t(), String.t(), keyword) :: :ok
  def disconnect!(client, id, container, opts \\ []) do
    client |> disconnect(id, container, opts) |> Result.unwrap!()
  end

  @prune_schema NimbleOptions.new!(
                  filters:
                    Options.filters("""
                    Only delete matching networks. Supports `:until` and `:label`, and `"label!"` for \
                    networks without a label.
                    """)
                )

  @doc """
  Deletes all networks that no container uses.

  **This includes networks of stopped setups**, whoever created them, unless `:filters` limits it.
  Returns a map with `"NetworksDeleted"`, which is `nil` if there were none.

  ## Options

  #{NimbleOptions.docs(@prune_schema)}

  ## Examples

      {:ok, %{"NetworksDeleted" => names}} =
        DockerElixir.Network.prune(client, filters: [label: "app=web"])

  """
  @doc since: "0.1.0"
  @spec prune(Client.t(), keyword) :: {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def prune(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @prune_schema)

    client
    |> Request.new(:post, ["networks", "prune"])
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.run_json()
  end

  @doc "Same as `prune/2`, but raises on error."
  @doc since: "0.1.0"
  @spec prune!(Client.t(), keyword) :: DockerElixir.json()
  def prune!(client, opts \\ []), do: client |> prune(opts) |> Result.unwrap!()
end
