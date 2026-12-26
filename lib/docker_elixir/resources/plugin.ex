defmodule DockerElixir.Plugin do
  @moduledoc """
  Install and manage plugins of the daemon, such as volume and network drivers.

  A plugin runs with privileges on the host, which have to be granted when installing it:

      {:ok, privileges} = DockerElixir.Plugin.get_privileges(client, "vieux/sshfs")
      # Look at the privileges before granting them.
      :ok = DockerElixir.Plugin.pull(client, "vieux/sshfs", privileges)
      :ok = DockerElixir.Plugin.enable(client, "vieux/sshfs")
  """

  import Kernel, except: [inspect: 2]

  alias DockerElixir.Client
  alias DockerElixir.Options
  alias DockerElixir.Request
  alias DockerElixir.Result

  @auth_schema NimbleOptions.new!(auth: Options.auth("Credentials for the registry."))

  @list_schema NimbleOptions.new!(
                 filters:
                   Options.filters("""
                   Only return matching plugins, such as `[capability: "volumedriver", enable: true]`.
                   """)
               )

  @doc """
  Lists the installed plugins.

  ## Options

  #{NimbleOptions.docs(@list_schema)}

  ## Examples

      {:ok, plugins} = DockerElixir.Plugin.list(client, filters: [enable: true])

  """
  @doc since: "0.1.0"
  @spec list(Client.t(), keyword) ::
          {:ok, [DockerElixir.json()]} | {:error, DockerElixir.error()}
  def list(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @list_schema)

    client
    |> Request.new(:get, ["plugins"])
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.run_list()
  end

  @doc "Same as `list/2`, but raises on error."
  @doc since: "0.1.0"
  @spec list!(Client.t(), keyword) :: [DockerElixir.json()]
  def list!(client, opts \\ []), do: client |> list(opts) |> Result.unwrap!()

  @doc """
  Returns the privileges that a plugin in a registry asks for.

  Pass the list to `pull/4` or `upgrade/5` to grant them.

  ## Options

  #{NimbleOptions.docs(@auth_schema)}

  ## Examples

      {:ok, [%{"Name" => "network", "Value" => ["host"]} | _]} =
        DockerElixir.Plugin.get_privileges(client, "vieux/sshfs")

  """
  @doc since: "0.1.0"
  @spec get_privileges(Client.t(), String.t(), keyword) ::
          {:ok, [DockerElixir.json()]} | {:error, DockerElixir.error()}
  def get_privileges(%Client{} = client, remote, opts \\ []) when is_binary(remote) do
    opts = NimbleOptions.validate!(opts, @auth_schema)

    client
    |> Request.new(:get, ["plugins", "privileges"])
    |> Request.put_query(remote: remote)
    |> Request.put_auth(opts[:auth])
    |> Request.run_list()
  end

  @doc "Same as `get_privileges/3`, but raises on error."
  @doc since: "0.1.0"
  @spec get_privileges!(Client.t(), String.t(), keyword) :: [DockerElixir.json()]
  def get_privileges!(client, remote, opts \\ []) do
    client |> get_privileges(remote, opts) |> Result.unwrap!()
  end

  @pull_schema NimbleOptions.new!(
                 auth: Options.auth("Credentials for the registry."),
                 name: [
                   type: :string,
                   doc: "Local name of the plugin. Defaults to the remote one."
                 ]
               )

  @doc """
  Installs a plugin from a registry, and grants it `privileges`.

  Fails if the list does not match what the plugin asks for, see `get_privileges/3`. The plugin is
  disabled until `enable/3` is called.

  ## Options

  #{NimbleOptions.docs(@pull_schema)}

  ## Examples

      :ok = DockerElixir.Plugin.pull(client, "vieux/sshfs", privileges, name: "sshfs")

  """
  @doc since: "0.1.0"
  @spec pull(Client.t(), String.t(), [DockerElixir.json()], keyword) ::
          :ok | {:error, DockerElixir.error()}
  def pull(%Client{} = client, remote, privileges, opts \\ [])
      when is_binary(remote) and is_list(privileges) do
    opts = NimbleOptions.validate!(opts, @pull_schema)

    client
    |> Request.new(:post, ["plugins", "pull"])
    |> Request.put_query(remote: remote, name: opts[:name])
    |> Request.put_auth(opts[:auth])
    |> Request.put_json(privileges)
    |> run_to_end()
  end

  @doc "Same as `pull/4`, but raises on error."
  @doc since: "0.1.0"
  @spec pull!(Client.t(), String.t(), [DockerElixir.json()], keyword) :: :ok
  def pull!(client, remote, privileges, opts \\ []) do
    client |> pull(remote, privileges, opts) |> Result.unwrap!()
  end

  @doc """
  Returns everything the daemon knows about an installed plugin.

  ## Examples

      {:ok, %{"Enabled" => true}} = DockerElixir.Plugin.inspect(client, "vieux/sshfs")

  """
  @doc since: "0.1.0"
  @spec inspect(Client.t(), String.t()) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def inspect(%Client{} = client, name) when is_binary(name) do
    client |> Request.new(:get, ["plugins", {:reference, name}, "json"]) |> Request.run_json()
  end

  @doc "Same as `inspect/2`, but raises on error."
  @doc since: "0.1.0"
  @spec inspect!(Client.t(), String.t()) :: DockerElixir.json()
  def inspect!(client, name), do: client |> inspect(name) |> Result.unwrap!()

  @delete_schema NimbleOptions.new!(
                   force: [
                     type: :boolean,
                     doc: "Disable the plugin first. Containers that use it may break."
                   ]
                 )

  @doc """
  Uninstalls a plugin.

  ## Options

  #{NimbleOptions.docs(@delete_schema)}

  ## Examples

      :ok = DockerElixir.Plugin.delete(client, "vieux/sshfs")

  """
  @doc since: "0.1.0"
  @spec delete(Client.t(), String.t(), keyword) :: :ok | {:error, DockerElixir.error()}
  def delete(%Client{} = client, name, opts \\ []) when is_binary(name) do
    opts = NimbleOptions.validate!(opts, @delete_schema)

    client
    |> Request.new(:delete, ["plugins", {:reference, name}])
    |> Request.put_query(force: opts[:force])
    |> Request.run()
  end

  @doc "Same as `delete/3`, but raises on error."
  @doc since: "0.1.0"
  @spec delete!(Client.t(), String.t(), keyword) :: :ok
  def delete!(client, name, opts \\ []), do: client |> delete(name, opts) |> Result.unwrap!()

  @enable_schema NimbleOptions.new!(
                   timeout: [
                     type: :non_neg_integer,
                     doc: "Seconds that the daemon waits for the plugin to answer."
                   ]
                 )

  @doc """
  Enables an installed plugin.

  ## Options

  #{NimbleOptions.docs(@enable_schema)}

  ## Examples

      :ok = DockerElixir.Plugin.enable(client, "vieux/sshfs", timeout: 30)

  """
  @doc since: "0.1.0"
  @spec enable(Client.t(), String.t(), keyword) :: :ok | {:error, DockerElixir.error()}
  def enable(%Client{} = client, name, opts \\ []) when is_binary(name) do
    opts = NimbleOptions.validate!(opts, @enable_schema)

    client
    |> Request.new(:post, ["plugins", {:reference, name}, "enable"])
    |> Request.put_query(timeout: opts[:timeout])
    |> Request.extend_receive_timeout(opts[:timeout])
    |> Request.run()
  end

  @doc "Same as `enable/3`, but raises on error."
  @doc since: "0.1.0"
  @spec enable!(Client.t(), String.t(), keyword) :: :ok
  def enable!(client, name, opts \\ []), do: client |> enable(name, opts) |> Result.unwrap!()

  @disable_schema NimbleOptions.new!(
                    force: [type: :boolean, doc: "Disable the plugin even if it is in use."]
                  )

  @doc """
  Disables a plugin without uninstalling it.

  ## Options

  #{NimbleOptions.docs(@disable_schema)}

  ## Examples

      :ok = DockerElixir.Plugin.disable(client, "vieux/sshfs")

  """
  @doc since: "0.1.0"
  @spec disable(Client.t(), String.t(), keyword) :: :ok | {:error, DockerElixir.error()}
  def disable(%Client{} = client, name, opts \\ []) when is_binary(name) do
    opts = NimbleOptions.validate!(opts, @disable_schema)

    client
    |> Request.new(:post, ["plugins", {:reference, name}, "disable"])
    |> Request.put_query(force: opts[:force])
    |> Request.run()
  end

  @doc "Same as `disable/3`, but raises on error."
  @doc since: "0.1.0"
  @spec disable!(Client.t(), String.t(), keyword) :: :ok
  def disable!(client, name, opts \\ []), do: client |> disable(name, opts) |> Result.unwrap!()

  @doc """
  Replaces an installed plugin with another version, and grants it `privileges`.

  The plugin has to be disabled. See `pull/4` about the privileges.

  ## Options

  #{NimbleOptions.docs(@auth_schema)}

  ## Examples

      :ok = DockerElixir.Plugin.upgrade(client, "sshfs", "vieux/sshfs:next", privileges)

  """
  @doc since: "0.1.0"
  @spec upgrade(Client.t(), String.t(), String.t(), [DockerElixir.json()], keyword) ::
          :ok | {:error, DockerElixir.error()}
  def upgrade(%Client{} = client, name, remote, privileges, opts \\ [])
      when is_binary(name) and is_binary(remote) and is_list(privileges) do
    opts = NimbleOptions.validate!(opts, @auth_schema)

    client
    |> Request.new(:post, ["plugins", {:reference, name}, "upgrade"])
    |> Request.put_query(remote: remote)
    |> Request.put_auth(opts[:auth])
    |> Request.put_json(privileges)
    |> run_to_end()
  end

  @doc "Same as `upgrade/5`, but raises on error."
  @doc since: "0.1.0"
  @spec upgrade!(Client.t(), String.t(), String.t(), [DockerElixir.json()], keyword) :: :ok
  def upgrade!(client, name, remote, privileges, opts \\ []) do
    client |> upgrade(name, remote, privileges, opts) |> Result.unwrap!()
  end

  @doc """
  Creates a plugin from a tar archive with its `config.json` and `rootfs` directory.

  ## Examples

      :ok = DockerElixir.Plugin.create(client, "jane/driver", File.stream!("plugin.tar", 65_536))

  """
  @doc since: "0.1.0"
  @spec create(Client.t(), String.t(), DockerElixir.body()) ::
          :ok | {:error, DockerElixir.error()}
  def create(%Client{} = client, name, tar) when is_binary(name) do
    client
    |> Request.new(:post, ["plugins", "create"])
    |> Request.put_query(name: name)
    |> Request.put_upload(tar)
    |> Request.run()
  end

  @doc "Same as `create/3`, but raises on error."
  @doc since: "0.1.0"
  @spec create!(Client.t(), String.t(), DockerElixir.body()) :: :ok
  def create!(client, name, tar), do: client |> create(name, tar) |> Result.unwrap!()

  @doc """
  Pushes a plugin to a registry.

  ## Options

  #{NimbleOptions.docs(@auth_schema)}

  ## Examples

      :ok = DockerElixir.Plugin.push(client, "jane/driver:1.0", auth: auth)

  """
  @doc since: "0.1.0"
  @spec push(Client.t(), String.t(), keyword) :: :ok | {:error, DockerElixir.error()}
  def push(%Client{} = client, name, opts \\ []) when is_binary(name) do
    opts = NimbleOptions.validate!(opts, @auth_schema)

    client
    |> Request.new(:post, ["plugins", {:reference, name}, "push"])
    |> Request.put_auth(opts[:auth])
    |> run_to_end()
  end

  @doc "Same as `push/3`, but raises on error."
  @doc since: "0.1.0"
  @spec push!(Client.t(), String.t(), keyword) :: :ok
  def push!(client, name, opts \\ []), do: client |> push(name, opts) |> Result.unwrap!()

  @doc """
  Changes the settings of a plugin.

  `settings` is a list of `"KEY=value"` strings. The plugin has to be disabled.

  ## Examples

      :ok = DockerElixir.Plugin.set(client, "vieux/sshfs", ["DEBUG=1"])

  """
  @doc since: "0.1.0"
  @spec set(Client.t(), String.t(), [String.t()]) :: :ok | {:error, DockerElixir.error()}
  def set(%Client{} = client, name, settings) when is_binary(name) and is_list(settings) do
    client
    |> Request.new(:post, ["plugins", {:reference, name}, "set"])
    |> Request.put_json(settings)
    |> Request.run()
  end

  @doc "Same as `set/3`, but raises on error."
  @doc since: "0.1.0"
  @spec set!(Client.t(), String.t(), [String.t()]) :: :ok
  def set!(client, name, settings), do: client |> set(name, settings) |> Result.unwrap!()

  # The daemon can report a failure after the success status, as it does for images.
  defp run_to_end(request) do
    with {:ok, _messages} <- Request.collect(request, :json_lines), do: :ok
  end
end
