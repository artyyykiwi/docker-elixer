defmodule DockerElixir.Secret do
  @moduledoc """
  Manage the secrets of a swarm.

  A secret is data that only the containers of the services that use it can read, as a file in
  `/run/secrets`. Use `DockerElixir.SwarmConfig` for settings that are not sensitive.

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
                     "Only return matching secrets, such as `[name: \"db-password\"]`."
                   )
               )

  @doc """
  Lists secrets, without their data.

  ## Options

  #{NimbleOptions.docs(@list_schema)}

  ## Examples

      {:ok, secrets} = DockerElixir.Secret.list(client, filters: [label: "app=web"])

  """
  @doc since: "0.1.0"
  @spec list(Client.t(), keyword) ::
          {:ok, [DockerElixir.json()]} | {:error, DockerElixir.error()}
  def list(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @list_schema)

    client
    |> Request.new(:get, ["secrets"])
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.run_list()
  end

  @doc "Same as `list/2`, but raises on error."
  @doc since: "0.1.0"
  @spec list!(Client.t(), keyword) :: [DockerElixir.json()]
  def list!(client, opts \\ []), do: client |> list(opts) |> Result.unwrap!()

  @doc """
  Creates a secret.

  `spec` is the request body from the API reference. Its `"Data"` has to be Base64-encoded. Returns a
  map with the `"ID"`, or an error with the reason `:conflict` if the name is taken.

  ## Examples

      spec = %{"Name" => "db-password", "Data" => Base.encode64(password)}
      {:ok, %{"ID" => id}} = DockerElixir.Secret.create(client, spec)

  """
  @doc since: "0.1.0"
  @spec create(Client.t(), DockerElixir.json()) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def create(%Client{} = client, %{} = spec) do
    client
    |> Request.new(:post, ["secrets", "create"])
    |> Request.put_json(spec)
    |> Request.run_json()
  end

  @doc "Same as `create/2`, but raises on error."
  @doc since: "0.1.0"
  @spec create!(Client.t(), DockerElixir.json()) :: DockerElixir.json()
  def create!(client, spec), do: client |> create(spec) |> Result.unwrap!()

  @doc """
  Returns information about a secret.

  The data is not included, and cannot be read back.

  ## Examples

      {:ok, %{"Spec" => %{"Name" => name}}} = DockerElixir.Secret.inspect(client, id)

  """
  @doc since: "0.1.0"
  @spec inspect(Client.t(), String.t()) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def inspect(%Client{} = client, id) when is_binary(id) do
    client |> Request.new(:get, ["secrets", id]) |> Request.run_json()
  end

  @doc "Same as `inspect/2`, but raises on error."
  @doc since: "0.1.0"
  @spec inspect!(Client.t(), String.t()) :: DockerElixir.json()
  def inspect!(client, id), do: client |> inspect(id) |> Result.unwrap!()

  @doc """
  Deletes a secret.

  Fails while a service uses it.

  ## Examples

      :ok = DockerElixir.Secret.delete(client, "db-password")

  """
  @doc since: "0.1.0"
  @spec delete(Client.t(), String.t()) :: :ok | {:error, DockerElixir.error()}
  def delete(%Client{} = client, id) when is_binary(id) do
    client |> Request.new(:delete, ["secrets", id]) |> Request.run()
  end

  @doc "Same as `delete/2`, but raises on error."
  @doc since: "0.1.0"
  @spec delete!(Client.t(), String.t()) :: :ok
  def delete!(client, id), do: client |> delete(id) |> Result.unwrap!()

  @doc """
  Changes the labels of a secret.

  Nothing else can be changed, so `spec` has to be the current `"Spec"` with other `"Labels"`.
  `version` is the current `["Version"]["Index"]`. The daemon refuses the update if the secret has
  changed since then.

  ## Examples

      {:ok, %{"ID" => id, "Spec" => spec, "Version" => %{"Index" => version}}} =
        DockerElixir.Secret.inspect(client, "db-password")

      spec = Map.put(spec, "Labels", %{"app" => "web"})
      :ok = DockerElixir.Secret.update(client, id, version, spec)

  """
  @doc since: "0.1.0"
  @spec update(Client.t(), String.t(), non_neg_integer, DockerElixir.json()) ::
          :ok | {:error, DockerElixir.error()}
  def update(%Client{} = client, id, version, %{} = spec)
      when is_binary(id) and is_integer(version) do
    client
    |> Request.new(:post, ["secrets", id, "update"])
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
