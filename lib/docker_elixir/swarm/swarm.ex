defmodule DockerElixir.Swarm do
  @moduledoc """
  Create a swarm, and join or leave one.

  A swarm is a group of Docker hosts that run services together. Most functions only work on a manager
  node, and return an error with the reason `:unavailable` elsewhere.

      {:ok, node_id} = DockerElixir.Swarm.init(client, %{"ListenAddr" => "0.0.0.0:2377"})
  """

  import Kernel, except: [inspect: 1]

  alias DockerElixir.Client
  alias DockerElixir.Request
  alias DockerElixir.Result

  @doc """
  Returns everything the daemon knows about the swarm.

  **The result holds the join tokens.** Anyone who has them can add nodes.

  ## Examples

      {:ok, %{"JoinTokens" => %{"Worker" => token}}} = DockerElixir.Swarm.inspect(client)

  """
  @doc since: "0.1.0"
  @spec inspect(Client.t()) :: {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def inspect(%Client{} = client) do
    client |> Request.new(:get, ["swarm"]) |> Request.run_json()
  end

  @doc "Same as `inspect/1`, but raises on error."
  @doc since: "0.1.0"
  @spec inspect!(Client.t()) :: DockerElixir.json()
  def inspect!(client), do: client |> inspect() |> Result.unwrap!()

  @doc """
  Creates a swarm with this daemon as its first manager.

  `config` is the request body from the API reference. Returns the ID of the node.

  ## Examples

      config = %{"ListenAddr" => "0.0.0.0:2377", "AdvertiseAddr" => "10.0.0.5"}
      {:ok, node_id} = DockerElixir.Swarm.init(client, config)

  """
  @doc since: "0.1.0"
  @spec init(Client.t(), DockerElixir.json()) ::
          {:ok, String.t()} | {:error, DockerElixir.error()}
  def init(%Client{} = client, %{} = config) do
    client
    |> Request.new(:post, ["swarm", "init"])
    |> Request.put_json(config)
    |> Request.run_json()
  end

  @doc "Same as `init/2`, but raises on error."
  @doc since: "0.1.0"
  @spec init!(Client.t(), DockerElixir.json()) :: String.t()
  def init!(client, config), do: client |> init(config) |> Result.unwrap!()

  @doc """
  Adds this daemon to an existing swarm.

  `config` is the request body from the API reference. The token decides whether the node becomes a
  worker or a manager.

  ## Examples

      :ok =
        DockerElixir.Swarm.join(client, %{
          "ListenAddr" => "0.0.0.0:2377",
          "RemoteAddrs" => ["10.0.0.5:2377"],
          "JoinToken" => token
        })

  """
  @doc since: "0.1.0"
  @spec join(Client.t(), DockerElixir.json()) :: :ok | {:error, DockerElixir.error()}
  def join(%Client{} = client, %{} = config) do
    client |> Request.new(:post, ["swarm", "join"]) |> Request.put_json(config) |> Request.run()
  end

  @doc "Same as `join/2`, but raises on error."
  @doc since: "0.1.0"
  @spec join!(Client.t(), DockerElixir.json()) :: :ok
  def join!(client, config), do: client |> join(config) |> Result.unwrap!()

  @leave_schema NimbleOptions.new!(
                  force: [
                    type: :boolean,
                    doc:
                      "Leave even if this is a manager. **Losing the last one destroys the swarm.**"
                  ]
                )

  @doc """
  Removes this daemon from the swarm.

  The tasks on this node stop.

  ## Options

  #{NimbleOptions.docs(@leave_schema)}

  ## Examples

      :ok = DockerElixir.Swarm.leave(client)

  """
  @doc since: "0.1.0"
  @spec leave(Client.t(), keyword) :: :ok | {:error, DockerElixir.error()}
  def leave(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @leave_schema)

    client
    |> Request.new(:post, ["swarm", "leave"])
    |> Request.put_query(force: opts[:force])
    |> Request.run()
  end

  @doc "Same as `leave/2`, but raises on error."
  @doc since: "0.1.0"
  @spec leave!(Client.t(), keyword) :: :ok
  def leave!(client, opts \\ []), do: client |> leave(opts) |> Result.unwrap!()

  @update_schema NimbleOptions.new!(
                   rotate_manager_token: [
                     type: :boolean,
                     doc: "Replace the token that managers join with."
                   ],
                   rotate_manager_unlock_key: [
                     type: :boolean,
                     doc: "Replace the key that unlocks managers."
                   ],
                   rotate_worker_token: [
                     type: :boolean,
                     doc: "Replace the token that workers join with."
                   ]
                 )

  @doc """
  Changes the settings of the swarm.

  `spec` replaces all settings, so start from the current `"Spec"`. `version` is the current
  `["Version"]["Index"]`. The daemon refuses the update if the swarm has changed since then.

  ## Options

  #{NimbleOptions.docs(@update_schema)}

  ## Examples

      {:ok, %{"Spec" => spec, "Version" => %{"Index" => version}}} =
        DockerElixir.Swarm.inspect(client)

      :ok = DockerElixir.Swarm.update(client, version, spec, rotate_worker_token: true)

  """
  @doc since: "0.1.0"
  @spec update(Client.t(), non_neg_integer, DockerElixir.json(), keyword) ::
          :ok | {:error, DockerElixir.error()}
  def update(%Client{} = client, version, %{} = spec, opts \\ []) when is_integer(version) do
    opts = NimbleOptions.validate!(opts, @update_schema)

    client
    |> Request.new(:post, ["swarm", "update"])
    |> Request.put_query(
      version: version,
      rotateManagerToken: opts[:rotate_manager_token],
      rotateManagerUnlockKey: opts[:rotate_manager_unlock_key],
      rotateWorkerToken: opts[:rotate_worker_token]
    )
    |> Request.put_json(spec)
    |> Request.run()
  end

  @doc "Same as `update/4`, but raises on error."
  @doc since: "0.1.0"
  @spec update!(Client.t(), non_neg_integer, DockerElixir.json(), keyword) :: :ok
  def update!(client, version, spec, opts \\ []) do
    client |> update(version, spec, opts) |> Result.unwrap!()
  end

  @doc """
  Returns the key that unlocks managers after a restart.

  The `"UnlockKey"` is empty unless the swarm has autolock turned on.

  ## Examples

      {:ok, %{"UnlockKey" => key}} = DockerElixir.Swarm.unlock_key(client)

  """
  @doc since: "0.1.0"
  @spec unlock_key(Client.t()) :: {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def unlock_key(%Client{} = client) do
    client |> Request.new(:get, ["swarm", "unlockkey"]) |> Request.run_json()
  end

  @doc "Same as `unlock_key/1`, but raises on error."
  @doc since: "0.1.0"
  @spec unlock_key!(Client.t()) :: DockerElixir.json()
  def unlock_key!(client), do: client |> unlock_key() |> Result.unwrap!()

  @doc """
  Unlocks a manager that was restarted, with the key from `unlock_key/1`.

  ## Examples

      :ok = DockerElixir.Swarm.unlock(client, "SWMKEY-1-...")

  """
  @doc since: "0.1.0"
  @spec unlock(Client.t(), String.t()) :: :ok | {:error, DockerElixir.error()}
  def unlock(%Client{} = client, key) when is_binary(key) do
    client
    |> Request.new(:post, ["swarm", "unlock"])
    |> Request.put_json(%{"UnlockKey" => key})
    |> Request.run()
  end

  @doc "Same as `unlock/2`, but raises on error."
  @doc since: "0.1.0"
  @spec unlock!(Client.t(), String.t()) :: :ok
  def unlock!(client, key), do: client |> unlock(key) |> Result.unwrap!()
end
