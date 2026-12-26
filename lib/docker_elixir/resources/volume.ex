defmodule DockerElixir.Volume do
  @moduledoc """
  Create and manage volumes, which keep data when containers are deleted.

      {:ok, %{"Name" => name}} = DockerElixir.Volume.create(client, %{"Name" => "pgdata"})

  Mount one with `"Binds" => ["pgdata:/var/lib/postgresql/data"]` in the `"HostConfig"` of a container.
  """

  import Kernel, except: [inspect: 2]

  alias DockerElixir.Client
  alias DockerElixir.Options
  alias DockerElixir.Request
  alias DockerElixir.Result

  @list_schema NimbleOptions.new!(
                 filters:
                   Options.filters("Only return matching volumes, such as `[dangling: true]`.")
               )

  @doc """
  Lists volumes.

  Returns a map with the `"Volumes"` and any `"Warnings"` of volume drivers. Either can be `nil`.

  ## Options

  #{NimbleOptions.docs(@list_schema)}

  ## Examples

      {:ok, %{"Volumes" => volumes}} = DockerElixir.Volume.list(client, filters: [name: "pg"])

  """
  @doc since: "0.1.0"
  @spec list(Client.t(), keyword) :: {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def list(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @list_schema)

    client
    |> Request.new(:get, ["volumes"])
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.run_json()
  end

  @doc "Same as `list/2`, but raises on error."
  @doc since: "0.1.0"
  @spec list!(Client.t(), keyword) :: DockerElixir.json()
  def list!(client, opts \\ []), do: client |> list(opts) |> Result.unwrap!()

  @doc """
  Creates a volume.

  `config` is the request body from the API reference. All settings are optional, and a volume without
  a `"Name"` gets a random one. Returns the volume.

  If a volume with the same name and driver exists, it is returned unchanged.

  ## Examples

      config = %{"Name" => "pgdata", "Labels" => %{"app" => "web"}}
      {:ok, %{"Mountpoint" => path}} = DockerElixir.Volume.create(client, config)

  """
  @doc since: "0.1.0"
  @spec create(Client.t(), DockerElixir.json()) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def create(%Client{} = client, %{} = config \\ %{}) do
    client
    |> Request.new(:post, ["volumes", "create"])
    |> Request.put_json(config)
    |> Request.run_json()
  end

  @doc "Same as `create/2`, but raises on error."
  @doc since: "0.1.0"
  @spec create!(Client.t(), DockerElixir.json()) :: DockerElixir.json()
  def create!(client, config \\ %{}), do: client |> create(config) |> Result.unwrap!()

  @doc """
  Returns everything the daemon knows about a volume.

  ## Examples

      {:ok, %{"Mountpoint" => path}} = DockerElixir.Volume.inspect(client, "pgdata")

  """
  @doc since: "0.1.0"
  @spec inspect(Client.t(), String.t()) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def inspect(%Client{} = client, name) when is_binary(name) do
    client |> Request.new(:get, ["volumes", name]) |> Request.run_json()
  end

  @doc "Same as `inspect/2`, but raises on error."
  @doc since: "0.1.0"
  @spec inspect!(Client.t(), String.t()) :: DockerElixir.json()
  def inspect!(client, name), do: client |> inspect(name) |> Result.unwrap!()

  @doc """
  Changes a cluster volume of a swarm.

  `version` is the current `["ClusterVolume"]["Version"]["Index"]` of the volume. The daemon refuses
  the update if the volume has changed since then. Only `"Availability"` in `spec` can be changed.

  ## Examples

      {:ok, %{"ClusterVolume" => %{"Spec" => spec, "Version" => %{"Index" => version}}}} =
        DockerElixir.Volume.inspect(client, "shared")

      spec = Map.put(spec, "Availability", "drain")
      :ok = DockerElixir.Volume.update(client, "shared", version, spec)

  """
  @doc since: "0.1.0"
  @spec update(Client.t(), String.t(), non_neg_integer, DockerElixir.json()) ::
          :ok | {:error, DockerElixir.error()}
  def update(%Client{} = client, name, version, %{} = spec)
      when is_binary(name) and is_integer(version) do
    client
    |> Request.new(:put, ["volumes", name])
    |> Request.put_query(version: version)
    |> Request.put_json(%{"Spec" => spec})
    |> Request.run()
  end

  @doc "Same as `update/4`, but raises on error."
  @doc since: "0.1.0"
  @spec update!(Client.t(), String.t(), non_neg_integer, DockerElixir.json()) :: :ok
  def update!(client, name, version, spec) do
    client |> update(name, version, spec) |> Result.unwrap!()
  end

  @delete_schema NimbleOptions.new!(
                   force: [
                     type: :boolean,
                     doc: "Succeed even if the volume does not exist or its driver fails."
                   ]
                 )

  @doc """
  Deletes a volume.

  **The data in it is lost.** Returns an error with the reason `:conflict` if a container uses the
  volume, even a stopped one.

  ## Options

  #{NimbleOptions.docs(@delete_schema)}

  ## Examples

      :ok = DockerElixir.Volume.delete(client, "pgdata")

  """
  @doc since: "0.1.0"
  @spec delete(Client.t(), String.t(), keyword) :: :ok | {:error, DockerElixir.error()}
  def delete(%Client{} = client, name, opts \\ []) when is_binary(name) do
    opts = NimbleOptions.validate!(opts, @delete_schema)

    client
    |> Request.new(:delete, ["volumes", name])
    |> Request.put_query(force: opts[:force])
    |> Request.run()
  end

  @doc "Same as `delete/3`, but raises on error."
  @doc since: "0.1.0"
  @spec delete!(Client.t(), String.t(), keyword) :: :ok
  def delete!(client, name, opts \\ []), do: client |> delete(name, opts) |> Result.unwrap!()

  @prune_schema NimbleOptions.new!(
                  filters:
                    Options.filters("""
                    Which volumes to delete. Supports `:all` and `:label`, and `"label!"` for volumes \
                    without a label.
                    """)
                )

  @doc """
  Deletes volumes that no container uses, **and the data in them**.

  By default, only anonymous volumes are deleted. With `filters: [all: true]`, named ones are too.

  Returns a map with `"VolumesDeleted"`, which is `nil` if there were none, and `"SpaceReclaimed"` in
  bytes.

  ## Options

  #{NimbleOptions.docs(@prune_schema)}

  ## Examples

      {:ok, %{"SpaceReclaimed" => bytes}} = DockerElixir.Volume.prune(client)

  """
  @doc since: "0.1.0"
  @spec prune(Client.t(), keyword) :: {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def prune(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @prune_schema)

    client
    |> Request.new(:post, ["volumes", "prune"])
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.run_json()
  end

  @doc "Same as `prune/2`, but raises on error."
  @doc since: "0.1.0"
  @spec prune!(Client.t(), keyword) :: DockerElixir.json()
  def prune!(client, opts \\ []), do: client |> prune(opts) |> Result.unwrap!()
end
