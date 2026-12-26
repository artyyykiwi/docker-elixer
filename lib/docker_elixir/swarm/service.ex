defmodule DockerElixir.Service do
  @moduledoc """
  Run and manage services in a swarm.

  A service keeps a number of containers running across the nodes of a swarm. Only works on a manager
  node, and returns an error with the reason `:unavailable` elsewhere.

      spec = %{
        "Name" => "web",
        "Mode" => %{"Replicated" => %{"Replicas" => 3}},
        "TaskTemplate" => %{"ContainerSpec" => %{"Image" => "nginx:alpine"}}
      }

      {:ok, %{"ID" => id}} = DockerElixir.Service.create(client, spec)
  """

  import Kernel, except: [inspect: 2]

  alias DockerElixir.Client
  alias DockerElixir.Logs
  alias DockerElixir.Options
  alias DockerElixir.Request
  alias DockerElixir.Result

  @list_schema NimbleOptions.new!(
                 filters:
                   Options.filters("Only return matching services, such as `[mode: \"global\"]`."),
                 status: [
                   type: :boolean,
                   doc: "Include the number of running and desired tasks as `\"ServiceStatus\"`."
                 ]
               )

  @doc """
  Lists services.

  ## Options

  #{NimbleOptions.docs(@list_schema)}

  ## Examples

      {:ok, services} = DockerElixir.Service.list(client, status: true)

  """
  @doc since: "0.1.0"
  @spec list(Client.t(), keyword) ::
          {:ok, [DockerElixir.json()]} | {:error, DockerElixir.error()}
  def list(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @list_schema)

    client
    |> Request.new(:get, ["services"])
    |> Request.put_query(status: opts[:status])
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.run_list()
  end

  @doc "Same as `list/2`, but raises on error."
  @doc since: "0.1.0"
  @spec list!(Client.t(), keyword) :: [DockerElixir.json()]
  def list!(client, opts \\ []), do: client |> list(opts) |> Result.unwrap!()

  @create_schema NimbleOptions.new!(
                   auth: Options.auth("Credentials that the nodes use to pull the image.")
                 )

  @doc """
  Creates a service.

  `spec` is the request body from the API reference. Returns a map with the `"ID"` and any
  `"Warnings"`. Does not wait until the tasks run.

  ## Options

  #{NimbleOptions.docs(@create_schema)}

  ## Examples

      spec = %{
        "Name" => "worker",
        "TaskTemplate" => %{"ContainerSpec" => %{"Image" => "app:1.0"}}
      }

      {:ok, %{"ID" => id}} = DockerElixir.Service.create(client, spec)

  """
  @doc since: "0.1.0"
  @spec create(Client.t(), DockerElixir.json(), keyword) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def create(%Client{} = client, %{} = spec, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @create_schema)

    client
    |> Request.new(:post, ["services", "create"])
    |> Request.put_auth(opts[:auth])
    |> Request.put_json(spec)
    |> Request.run_json()
  end

  @doc "Same as `create/3`, but raises on error."
  @doc since: "0.1.0"
  @spec create!(Client.t(), DockerElixir.json(), keyword) :: DockerElixir.json()
  def create!(client, spec, opts \\ []), do: client |> create(spec, opts) |> Result.unwrap!()

  @inspect_schema NimbleOptions.new!(
                    insert_defaults: [
                      type: :boolean,
                      doc: "Fill empty fields with default values."
                    ]
                  )

  @doc """
  Returns everything the swarm knows about a service.

  ## Options

  #{NimbleOptions.docs(@inspect_schema)}

  ## Examples

      {:ok, %{"Spec" => spec}} = DockerElixir.Service.inspect(client, "web")

  """
  @doc since: "0.1.0"
  @spec inspect(Client.t(), String.t(), keyword) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def inspect(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @inspect_schema)

    client
    |> Request.new(:get, ["services", id])
    |> Request.put_query(insertDefaults: opts[:insert_defaults])
    |> Request.run_json()
  end

  @doc "Same as `inspect/3`, but raises on error."
  @doc since: "0.1.0"
  @spec inspect!(Client.t(), String.t(), keyword) :: DockerElixir.json()
  def inspect!(client, id, opts \\ []), do: client |> inspect(id, opts) |> Result.unwrap!()

  @doc """
  Deletes a service, and stops its containers.

  ## Examples

      :ok = DockerElixir.Service.delete(client, "web")

  """
  @doc since: "0.1.0"
  @spec delete(Client.t(), String.t()) :: :ok | {:error, DockerElixir.error()}
  def delete(%Client{} = client, id) when is_binary(id) do
    client |> Request.new(:delete, ["services", id]) |> Request.run()
  end

  @doc "Same as `delete/2`, but raises on error."
  @doc since: "0.1.0"
  @spec delete!(Client.t(), String.t()) :: :ok
  def delete!(client, id), do: client |> delete(id) |> Result.unwrap!()

  @update_schema NimbleOptions.new!(
                   auth: Options.auth("Credentials that the nodes use to pull the image."),
                   registry_auth_from: [
                     type: {:in, [:previous_spec, :spec]},
                     doc: "Which stored credentials to use if `:auth` is not given."
                   ],
                   rollback: [
                     type: {:in, [:previous]},
                     doc: "Go back to the previous settings. `spec` is ignored then."
                   ]
                 )

  @doc """
  Changes a service, and replaces its containers if needed.

  `spec` replaces all settings, so start from the current `"Spec"`. `version` is the current
  `["Version"]["Index"]`. The daemon refuses the update if the service has changed since then.

  Returns a map with any `"Warnings"`. Does not wait until the update is done.

  ## Options

  #{NimbleOptions.docs(@update_schema)}

  ## Examples

      {:ok, %{"Spec" => spec, "Version" => %{"Index" => version}}} =
        DockerElixir.Service.inspect(client, "web")

      spec = put_in(spec["Mode"]["Replicated"]["Replicas"], 5)
      {:ok, _warnings} = DockerElixir.Service.update(client, "web", version, spec)

  """
  @doc since: "0.1.0"
  @spec update(Client.t(), String.t(), non_neg_integer, DockerElixir.json(), keyword) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def update(%Client{} = client, id, version, %{} = spec, opts \\ [])
      when is_binary(id) and is_integer(version) do
    opts = NimbleOptions.validate!(opts, @update_schema)

    client
    |> Request.new(:post, ["services", id, "update"])
    |> Request.put_query(
      version: version,
      registryAuthFrom: auth_source(opts[:registry_auth_from]),
      rollback: opts[:rollback]
    )
    |> Request.put_auth(opts[:auth])
    |> Request.put_json(spec)
    |> Request.run_json()
  end

  @doc "Same as `update/5`, but raises on error."
  @doc since: "0.1.0"
  @spec update!(Client.t(), String.t(), non_neg_integer, DockerElixir.json(), keyword) ::
          DockerElixir.json()
  def update!(client, id, version, spec, opts \\ []) do
    client |> update(id, version, spec, opts) |> Result.unwrap!()
  end

  defp auth_source(:previous_spec), do: "previous-spec"
  defp auth_source(source), do: source

  @logs_options Logs.options(Logs.details_option())
  @logs_schema NimbleOptions.new!(@logs_options)

  @doc """
  Returns what the containers of a service have written so far.

  The output of all containers is mixed. Use `details: true` to tell them apart. See
  `DockerElixir.Container.logs/3` for the format and the limits.

  ## Options

  #{NimbleOptions.docs(@logs_schema)}

  ## Examples

      {:ok, frames} = DockerElixir.Service.logs(client, "web", tail: 100)

  """
  @doc since: "0.1.0"
  @spec logs(Client.t(), String.t(), keyword) ::
          {:ok, [DockerElixir.frame()]} | {:error, DockerElixir.error()}
  def logs(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @logs_schema)
    client |> Logs.request(["services", id, "logs"], opts) |> Request.collect(:frames)
  end

  @doc "Same as `logs/3`, but raises on error."
  @doc since: "0.1.0"
  @spec logs!(Client.t(), String.t(), keyword) :: [DockerElixir.frame()]
  def logs!(client, id, opts \\ []), do: client |> logs(id, opts) |> Result.unwrap!()

  @stream_logs_schema NimbleOptions.new!(
                        Logs.follow_option("Wait for new output.") ++ @logs_options
                      )

  @doc """
  Streams the output of the containers of a service.

  With `follow: true`, **the stream does not end**, and blocks while nothing is written. The stream
  raises `DockerElixir.APIError` or `DockerElixir.TransportError` on failure.

  ## Options

  #{NimbleOptions.docs(@stream_logs_schema)}

  ## Examples

      client
      |> DockerElixir.Service.stream_logs!("web", follow: true, tail: 0)
      |> Enum.each(fn {_stream, data} -> IO.write(data) end)

  """
  @doc since: "0.1.0"
  @spec stream_logs!(Client.t(), String.t(), keyword) :: Enumerable.t(DockerElixir.frame())
  def stream_logs!(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @stream_logs_schema)
    client |> Logs.request(["services", id, "logs"], opts) |> Request.stream!(:frames)
  end
end
