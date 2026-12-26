defmodule DockerElixir.Node do
  @moduledoc """
  Manage the nodes of a swarm.

  Only works on a manager node, and returns an error with the reason `:unavailable` elsewhere.
  """

  import Kernel, except: [inspect: 2]

  alias DockerElixir.Client
  alias DockerElixir.Options
  alias DockerElixir.Request
  alias DockerElixir.Result

  @list_schema NimbleOptions.new!(
                 filters:
                   Options.filters("Only return matching nodes, such as `[role: \"manager\"]`.")
               )

  @doc """
  Lists the nodes of the swarm.

  ## Options

  #{NimbleOptions.docs(@list_schema)}

  ## Examples

      {:ok, nodes} = DockerElixir.Node.list(client, filters: [role: "worker"])

  """
  @doc since: "0.1.0"
  @spec list(Client.t(), keyword) ::
          {:ok, [DockerElixir.json()]} | {:error, DockerElixir.error()}
  def list(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @list_schema)

    client
    |> Request.new(:get, ["nodes"])
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.run_list()
  end

  @doc "Same as `list/2`, but raises on error."
  @doc since: "0.1.0"
  @spec list!(Client.t(), keyword) :: [DockerElixir.json()]
  def list!(client, opts \\ []), do: client |> list(opts) |> Result.unwrap!()

  @doc """
  Returns everything the swarm knows about a node.

  `id` can also be the hostname of the node.

  ## Examples

      {:ok, %{"Swarm" => %{"NodeID" => own_id}}} = DockerElixir.System.info(client)
      {:ok, %{"Status" => %{"State" => "ready"}}} = DockerElixir.Node.inspect(client, own_id)

  """
  @doc since: "0.1.0"
  @spec inspect(Client.t(), String.t()) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def inspect(%Client{} = client, id) when is_binary(id) do
    client |> Request.new(:get, ["nodes", id]) |> Request.run_json()
  end

  @doc "Same as `inspect/2`, but raises on error."
  @doc since: "0.1.0"
  @spec inspect!(Client.t(), String.t()) :: DockerElixir.json()
  def inspect!(client, id), do: client |> inspect(id) |> Result.unwrap!()

  @delete_schema NimbleOptions.new!(
                   force: [
                     type: :boolean,
                     doc: "Remove the node even if it has not left the swarm."
                   ]
                 )

  @doc """
  Removes a node from the swarm.

  ## Options

  #{NimbleOptions.docs(@delete_schema)}

  ## Examples

      :ok = DockerElixir.Node.delete(client, "worker-3", force: true)

  """
  @doc since: "0.1.0"
  @spec delete(Client.t(), String.t(), keyword) :: :ok | {:error, DockerElixir.error()}
  def delete(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @delete_schema)

    client
    |> Request.new(:delete, ["nodes", id])
    |> Request.put_query(force: opts[:force])
    |> Request.run()
  end

  @doc "Same as `delete/3`, but raises on error."
  @doc since: "0.1.0"
  @spec delete!(Client.t(), String.t(), keyword) :: :ok
  def delete!(client, id, opts \\ []), do: client |> delete(id, opts) |> Result.unwrap!()

  @doc """
  Changes the role, availability or labels of a node.

  `spec` replaces all settings, so start from the current `"Spec"`. `version` is the current
  `["Version"]["Index"]`. The daemon refuses the update if the node has changed since then.

  ## Examples

      {:ok, %{"ID" => id, "Spec" => spec, "Version" => %{"Index" => version}}} =
        DockerElixir.Node.inspect(client, "worker-3")

      :ok = DockerElixir.Node.update(client, id, version, %{spec | "Availability" => "drain"})

  """
  @doc since: "0.1.0"
  @spec update(Client.t(), String.t(), non_neg_integer, DockerElixir.json()) ::
          :ok | {:error, DockerElixir.error()}
  def update(%Client{} = client, id, version, %{} = spec)
      when is_binary(id) and is_integer(version) do
    client
    |> Request.new(:post, ["nodes", id, "update"])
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
