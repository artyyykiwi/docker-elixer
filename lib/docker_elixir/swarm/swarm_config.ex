defmodule DockerElixir.SwarmConfig do
  @moduledoc """
  Manage the configs of a swarm.

  A config is a file that a swarm hands out to the containers of a service. Use `DockerElixir.Secret`
  for sensitive data. This is the `Config` resource of the Engine API. It has nothing to do with the
  settings of the client.

  Only works on a manager node, and returns an error with the reason `:unavailable` elsewhere.
  """

  import Kernel, except: [inspect: 2]

  alias DockerElixir.Client
  alias DockerElixir.Options
  alias DockerElixir.Request
  alias DockerElixir.Result

  @list_schema NimbleOptions.new!(
                 filters:
                   Options.filters(
                     "Only return matching configs, such as `[name: \"nginx-conf\"]`."
                   )
               )

  @doc """
  Lists configs.

  ## Options

  #{NimbleOptions.docs(@list_schema)}

  ## Examples

      {:ok, configs} = DockerElixir.SwarmConfig.list(client, filters: [label: "app=web"])

  """
  @doc since: "0.1.0"
  @spec list(Client.t(), keyword) ::
          {:ok, [DockerElixir.json()]} | {:error, DockerElixir.error()}
  def list(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @list_schema)

    client
    |> Request.new(:get, ["configs"])
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.run_list()
  end

  @doc "Same as `list/2`, but raises on error."
  @doc since: "0.1.0"
  @spec list!(Client.t(), keyword) :: [DockerElixir.json()]
  def list!(client, opts \\ []), do: client |> list(opts) |> Result.unwrap!()

  @doc """
  Creates a config.

  `spec` is the request body from the API reference. Its `"Data"` has to be Base64-encoded. Returns a
  map with the `"ID"`, or an error with the reason `:conflict` if the name is taken.

  ## Examples

      spec = %{"Name" => "nginx-conf", "Data" => Base.encode64(contents)}
      {:ok, %{"ID" => id}} = DockerElixir.SwarmConfig.create(client, spec)

  """
  @doc since: "0.1.0"
  @spec create(Client.t(), DockerElixir.json()) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def create(%Client{} = client, %{} = spec) do
    client
    |> Request.new(:post, ["configs", "create"])
    |> Request.put_json(spec)
    |> Request.run_json()
  end

  @doc "Same as `create/2`, but raises on error."
  @doc since: "0.1.0"
  @spec create!(Client.t(), DockerElixir.json()) :: DockerElixir.json()
  def create!(client, spec), do: client |> create(spec) |> Result.unwrap!()

  @doc """
  Returns a config, including its Base64-encoded data.

  ## Examples

      {:ok, %{"Spec" => %{"Name" => name}}} = DockerElixir.SwarmConfig.inspect(client, id)

  """
  @doc since: "0.1.0"
  @spec inspect(Client.t(), String.t()) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def inspect(%Client{} = client, id) when is_binary(id) do
    client |> Request.new(:get, ["configs", id]) |> Request.run_json()
  end

  @doc "Same as `inspect/2`, but raises on error."
  @doc since: "0.1.0"
  @spec inspect!(Client.t(), String.t()) :: DockerElixir.json()
  def inspect!(client, id), do: client |> inspect(id) |> Result.unwrap!()

  @doc """
  Deletes a config.

  Fails while a service uses it.

  ## Examples

      :ok = DockerElixir.SwarmConfig.delete(client, "nginx-conf")

  """
  @doc since: "0.1.0"
  @spec delete(Client.t(), String.t()) :: :ok | {:error, DockerElixir.error()}
  def delete(%Client{} = client, id) when is_binary(id) do
    client |> Request.new(:delete, ["configs", id]) |> Request.run()
  end

  @doc "Same as `delete/2`, but raises on error."
  @doc since: "0.1.0"
  @spec delete!(Client.t(), String.t()) :: :ok
  def delete!(client, id), do: client |> delete(id) |> Result.unwrap!()

  @doc """
  Changes the labels of a config.

  Nothing else can be changed, so `spec` has to be the current `"Spec"` with other `"Labels"`.
  `version` is the current `["Version"]["Index"]`. The daemon refuses the update if the config has
  changed since then.

  ## Examples

      {:ok, %{"ID" => id, "Spec" => spec, "Version" => %{"Index" => version}}} =
        DockerElixir.SwarmConfig.inspect(client, "nginx-conf")

      spec = Map.put(spec, "Labels", %{"app" => "web"})
      :ok = DockerElixir.SwarmConfig.update(client, id, version, spec)

  """
  @doc since: "0.1.0"
  @spec update(Client.t(), String.t(), non_neg_integer, DockerElixir.json()) ::
          :ok | {:error, DockerElixir.error()}
  def update(%Client{} = client, id, version, %{} = spec)
      when is_binary(id) and is_integer(version) do
    client
    |> Request.new(:post, ["configs", id, "update"])
    |> Request.put_query(version: version)
    |> Request.put_json(spec)
    |> Request.run()
  end

  @doc "Same as `update/4`, but raises on error."
  @doc since: "0.1.0"
  @spec update!(Client.t(), String.t(), non_neg_integer, DockerElixir.json()) :: :ok
  def update!(client, id, version, spec) do
    client |> update(id, version, spec) |> Result.unwrap!()
  end
end
