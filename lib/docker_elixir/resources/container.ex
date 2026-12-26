defmodule DockerElixir.Container do
  @moduledoc """
  Create, run and look into containers.

  Functions take the ID of a container, a unique prefix of it, or its name.

      {:ok, %{"Id" => id}} =
        DockerElixir.Container.create(client, %{"Image" => "nginx:alpine"}, name: "web")

      :ok = DockerElixir.Container.start(client, id)
      {:ok, logs} = DockerElixir.Container.logs(client, "web", tail: 10)
      :ok = DockerElixir.Container.delete(client, "web", force: true)

  To run a command in a new container and get its output, use `DockerElixir.run/3`. To run one in an
  existing container, use `DockerElixir.Exec`.
  """

  import Kernel, except: [inspect: 2]

  alias DockerElixir.Client
  alias DockerElixir.Logs
  alias DockerElixir.Options
  alias DockerElixir.Request
  alias DockerElixir.Result
  alias DockerElixir.Session

  @detach_keys_doc """
  Key sequence that detaches from the container, such as `"ctrl-p,ctrl-q"`.
  """

  @list_schema NimbleOptions.new!(
                 all: [type: :boolean, doc: "Include containers that are not running."],
                 filters:
                   Options.filters(
                     "Only return matching containers, such as `[label: \"app=web\"]`. " <>
                       "A `:status` filter also finds containers that are not running."
                   ),
                 limit: [
                   type: :pos_integer,
                   doc: "Return this many of the latest containers, running or not."
                 ],
                 size: [
                   type: :boolean,
                   doc:
                     "Include the disk usage as `\"SizeRw\"` and `\"SizeRootFs\"`. This is slow."
                 ]
               )

  @doc """
  Lists containers.

  Only returns running containers unless told otherwise. The entries have fewer details than the
  result of `inspect/3`.

  ## Options

  #{NimbleOptions.docs(@list_schema)}

  ## Examples

      {:ok, containers} = DockerElixir.Container.list(client, all: true)
      {:ok, stopped} = DockerElixir.Container.list(client, filters: [status: "exited"])

  """
  @doc since: "0.1.0"
  @spec list(Client.t(), keyword) ::
          {:ok, [DockerElixir.json()]} | {:error, DockerElixir.error()}
  def list(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @list_schema)

    client
    |> Request.new(:get, ["containers", "json"])
    |> Request.put_query(all: opts[:all], limit: opts[:limit], size: opts[:size])
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.run_list()
  end

  @doc "Same as `list/2`, but raises on error."
  @doc since: "0.1.0"
  @spec list!(Client.t(), keyword) :: [DockerElixir.json()]
  def list!(client, opts \\ []), do: client |> list(opts) |> Result.unwrap!()

  @create_schema NimbleOptions.new!(
                   name: [
                     type: :string,
                     doc: "Name of the container. The default is a random one."
                   ],
                   platform: [
                     type: :string,
                     doc: "Platform of the image to use, such as `\"linux/arm64\"`."
                   ]
                 )

  @doc """
  Creates a container without starting it.

  `config` is the request body from the API reference. `"Image"` is required, and settings of the
  host, such as mounts and limits, go under `"HostConfig"`.

  Returns a map with the `"Id"` and a list of `"Warnings"`, or an error with the reason `:not_found`
  if the image does not exist locally. This function does not pull it, see
  `DockerElixir.Image.pull/3`.

  ## Options

  #{NimbleOptions.docs(@create_schema)}

  ## Examples

      config = %{
        "Image" => "postgres:17",
        "Env" => ["POSTGRES_PASSWORD=secret"],
        "HostConfig" => %{
          "Binds" => ["pgdata:/var/lib/postgresql/data"],
          "PortBindings" => %{"5432/tcp" => [%{"HostPort" => "5432"}]}
        }
      }

      {:ok, %{"Id" => id}} = DockerElixir.Container.create(client, config, name: "db")

  """
  @doc since: "0.1.0"
  @spec create(Client.t(), DockerElixir.json(), keyword) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def create(%Client{} = client, %{} = config, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @create_schema)

    client
    |> Request.new(:post, ["containers", "create"])
    |> Request.put_query(name: opts[:name], platform: opts[:platform])
    |> Request.put_json(config)
    |> Request.run_json()
  end

  @doc "Same as `create/3`, but raises on error."
  @doc since: "0.1.0"
  @spec create!(Client.t(), DockerElixir.json(), keyword) :: DockerElixir.json()
  def create!(client, config, opts \\ []) do
    client |> create(config, opts) |> Result.unwrap!()
  end

  @inspect_schema NimbleOptions.new!(
                    size: [
                      type: :boolean,
                      doc: "Include the disk usage as `\"SizeRw\"` and `\"SizeRootFs\"`."
                    ]
                  )

  @doc """
  Returns everything the daemon knows about a container.

  ## Options

  #{NimbleOptions.docs(@inspect_schema)}

  ## Examples

      {:ok, %{"State" => %{"Status" => "running"}}} = DockerElixir.Container.inspect(client, "web")

  """
  @doc since: "0.1.0"
  @spec inspect(Client.t(), String.t(), keyword) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def inspect(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @inspect_schema)

    client
    |> Request.new(:get, ["containers", id, "json"])
    |> Request.put_query(size: opts[:size])
    |> Request.run_json()
  end

  @doc "Same as `inspect/3`, but raises on error."
  @doc since: "0.1.0"
  @spec inspect!(Client.t(), String.t(), keyword) :: DockerElixir.json()
  def inspect!(client, id, opts \\ []), do: client |> inspect(id, opts) |> Result.unwrap!()

  @top_schema NimbleOptions.new!(
                ps_args: [
                  type: :string,
                  doc: "Arguments for `ps`, such as `\"aux\"`. The daemon defaults to `\"-ef\"`."
                ]
              )

  @doc """
  Lists the processes that run in a container.

  Returns a map with the column names as `"Titles"` and one list per process as `"Processes"`. The
  daemon runs `ps` on the host for this, so it does not work on Windows.

  ## Options

  #{NimbleOptions.docs(@top_schema)}

  ## Examples

      {:ok, %{"Titles" => titles, "Processes" => rows}} = DockerElixir.Container.top(client, "web")

  """
  @doc since: "0.1.0"
  @spec top(Client.t(), String.t(), keyword) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def top(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @top_schema)

    client
    |> Request.new(:get, ["containers", id, "top"])
    |> Request.put_query(ps_args: opts[:ps_args])
    |> Request.run_json()
  end

  @doc "Same as `top/3`, but raises on error."
  @doc since: "0.1.0"
  @spec top!(Client.t(), String.t(), keyword) :: DockerElixir.json()
  def top!(client, id, opts \\ []), do: client |> top(id, opts) |> Result.unwrap!()

  @logs_options Logs.options(until: Options.timestamp("Only return output before this time."))
  @logs_schema NimbleOptions.new!(@logs_options)

  @doc """
  Returns what a container has written so far.

  The output is a list of `{stream, data}` tuples in the order it was written. It is loaded into
  memory as a whole, so limit it with `:tail` or `:since`, or use `stream_logs!/3`.

  Only works with logging drivers that can be read, such as `json-file`, `local` and `journald`.

  ## Options

  #{NimbleOptions.docs(@logs_schema)}

  ## Examples

      {:ok, [stdout: "ready\\n", stderr: "warning: low memory\\n"]} =
        DockerElixir.Container.logs(client, "web", tail: 2)

      {:ok, frames} = DockerElixir.Container.logs(client, "web", stderr: false)
      text = Enum.map_join(frames, fn {:stdout, data} -> data end)

  """
  @doc since: "0.1.0"
  @spec logs(Client.t(), String.t(), keyword) ::
          {:ok, [DockerElixir.frame()]} | {:error, DockerElixir.error()}
  def logs(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @logs_schema)
    client |> Logs.request(["containers", id, "logs"], opts) |> Request.collect(:frames)
  end

  @doc "Same as `logs/3`, but raises on error."
  @doc since: "0.1.0"
  @spec logs!(Client.t(), String.t(), keyword) :: [DockerElixir.frame()]
  def logs!(client, id, opts \\ []), do: client |> logs(id, opts) |> Result.unwrap!()

  @stream_logs_schema NimbleOptions.new!(
                        Logs.follow_option("Wait for new output until the container stops.") ++
                          @logs_options
                      )

  @doc """
  Streams the output of a container.

  With `follow: true`, **the stream lasts as long as the container runs**, and blocks while it writes
  nothing. Enumerate it in a process of its own.

  The stream raises `DockerElixir.APIError` or `DockerElixir.TransportError` on failure. See `logs/3`
  for the format.

  ## Options

  #{NimbleOptions.docs(@stream_logs_schema)}

  ## Examples

      client
      |> DockerElixir.Container.stream_logs!("web", follow: true, tail: 0)
      |> Enum.each(fn {_stream, data} -> IO.write(data) end)

  """
  @doc since: "0.1.0"
  @spec stream_logs!(Client.t(), String.t(), keyword) :: Enumerable.t(DockerElixir.frame())
  def stream_logs!(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @stream_logs_schema)
    client |> Logs.request(["containers", id, "logs"], opts) |> Request.stream!(:frames)
  end

  @doc """
  Lists the files that changed since the container was created.

  Each entry has a `"Path"` and a `"Kind"`: 0 for modified, 1 for added and 2 for deleted.

  ## Examples

      {:ok, [%{"Kind" => 1, "Path" => "/tmp/cache"}]} = DockerElixir.Container.changes(client, "web")

  """
  @doc since: "0.1.0"
  @spec changes(Client.t(), String.t()) ::
          {:ok, [DockerElixir.json()]} | {:error, DockerElixir.error()}
  def changes(%Client{} = client, id) when is_binary(id) do
    client |> Request.new(:get, ["containers", id, "changes"]) |> Request.run_list()
  end

  @doc "Same as `changes/2`, but raises on error."
  @doc since: "0.1.0"
  @spec changes!(Client.t(), String.t()) :: [DockerElixir.json()]
  def changes!(client, id), do: client |> changes(id) |> Result.unwrap!()

  @doc """
  Returns the whole filesystem of a container as a tar archive.

  The archive is loaded into memory. Use `stream_export!/2` for anything but small containers.
  Volumes are not included.

  ## Examples

      {:ok, tar} = DockerElixir.Container.export(client, "web")

  """
  @doc since: "0.1.0"
  @spec export(Client.t(), String.t()) :: {:ok, binary} | {:error, DockerElixir.error()}
  def export(%Client{} = client, id) when is_binary(id) do
    client |> export_request(id) |> Request.collect_binary()
  end

  @doc "Same as `export/2`, but raises on error."
  @doc since: "0.1.0"
  @spec export!(Client.t(), String.t()) :: binary
  def export!(client, id), do: client |> export(id) |> Result.unwrap!()

  @doc """
  Streams the whole filesystem of a container as a tar archive.

  Volumes are not included. The stream raises `DockerElixir.APIError` or
  `DockerElixir.TransportError` on failure.

  ## Examples

      client
      |> DockerElixir.Container.stream_export!("web")
      |> Stream.into(File.stream!("web.tar"))
      |> Stream.run()

  """
  @doc since: "0.1.0"
  @spec stream_export!(Client.t(), String.t()) :: Enumerable.t(binary)
  def stream_export!(%Client{} = client, id) when is_binary(id) do
    client |> export_request(id) |> Request.stream!(:chunks)
  end

  defp export_request(client, id), do: Request.new(client, :get, ["containers", id, "export"])

  @stats_schema NimbleOptions.new!(
                  one_shot: [
                    type: :boolean,
                    doc: """
                    Return at once instead of after two measurements. `"precpu_stats"` is empty then, \
                    so the CPU usage cannot be calculated.
                    """
                  ]
                )

  @doc """
  Returns the current CPU, memory, network and disk usage of a container.

  Takes one to two seconds, because the daemon measures twice. The CPU usage in percent is the
  difference between `"cpu_stats"` and `"precpu_stats"`:

      cpu = stats["cpu_stats"]
      previous = stats["precpu_stats"]
      used = cpu["cpu_usage"]["total_usage"] - previous["cpu_usage"]["total_usage"]
      available = cpu["system_cpu_usage"] - previous["system_cpu_usage"]
      percent = used / available * cpu["online_cpus"] * 100

  ## Options

  #{NimbleOptions.docs(@stats_schema)}

  ## Examples

      {:ok, %{"memory_stats" => %{"usage" => bytes}}} = DockerElixir.Container.stats(client, "web")

  """
  @doc since: "0.1.0"
  @spec stats(Client.t(), String.t(), keyword) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def stats(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @stats_schema)

    client
    |> Request.new(:get, ["containers", id, "stats"])
    |> Request.put_query([{"stream", false}, {"one-shot", opts[:one_shot]}])
    |> Request.run_json()
  end

  @doc "Same as `stats/3`, but raises on error."
  @doc since: "0.1.0"
  @spec stats!(Client.t(), String.t(), keyword) :: DockerElixir.json()
  def stats!(client, id, opts \\ []), do: client |> stats(id, opts) |> Result.unwrap!()

  @doc """
  Streams the resource usage of a container, about once per second.

  **The stream does not end** before the container is removed, not even when it stops. It raises
  `DockerElixir.APIError` or `DockerElixir.TransportError` on failure. See `stats/3` for the format.

  ## Examples

      client
      |> DockerElixir.Container.stream_stats!("web")
      |> Stream.map(& &1["memory_stats"]["usage"])
      |> Enum.take(10)

  """
  @doc since: "0.1.0"
  @spec stream_stats!(Client.t(), String.t()) :: Enumerable.t(DockerElixir.json())
  def stream_stats!(%Client{} = client, id) when is_binary(id) do
    client
    |> Request.new(:get, ["containers", id, "stats"])
    |> Request.put_query(stream: true)
    |> Request.put_receive_timeout(:infinity)
    |> Request.stream!(:json_lines)
  end

  @resize_schema NimbleOptions.new!(
                   height: [type: :non_neg_integer, required: true, doc: "Number of rows."],
                   width: [type: :non_neg_integer, required: true, doc: "Number of columns."]
                 )

  @doc """
  Changes the size of the terminal of a container.

  The container has to be running and to have been created with `"Tty" => true`.

  ## Options

  #{NimbleOptions.docs(@resize_schema)}

  ## Examples

      :ok = DockerElixir.Container.resize(client, "shell", height: 40, width: 120)

  """
  @doc since: "0.1.0"
  @spec resize(Client.t(), String.t(), keyword) :: :ok | {:error, DockerElixir.error()}
  def resize(%Client{} = client, id, opts) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @resize_schema)

    client
    |> Request.new(:post, ["containers", id, "resize"])
    |> Request.put_query(h: opts[:height], w: opts[:width])
    |> Request.run()
  end

  @doc "Same as `resize/3`, but raises on error."
  @doc since: "0.1.0"
  @spec resize!(Client.t(), String.t(), keyword) :: :ok
  def resize!(client, id, opts), do: client |> resize(id, opts) |> Result.unwrap!()

  @start_schema NimbleOptions.new!(detach_keys: [type: :string, doc: @detach_keys_doc])

  @doc """
  Starts a container.

  Returns `:ok` if the container is already running. It does not wait until the process in the
  container is ready.

  ## Options

  #{NimbleOptions.docs(@start_schema)}

  ## Examples

      :ok = DockerElixir.Container.start(client, "web")

  """
  @doc since: "0.1.0"
  @spec start(Client.t(), String.t(), keyword) :: :ok | {:error, DockerElixir.error()}
  def start(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @start_schema)

    client
    |> Request.new(:post, ["containers", id, "start"])
    |> Request.put_query(detachKeys: opts[:detach_keys])
    |> Request.run()
  end

  @doc "Same as `start/3`, but raises on error."
  @doc since: "0.1.0"
  @spec start!(Client.t(), String.t(), keyword) :: :ok
  def start!(client, id, opts \\ []), do: client |> start(id, opts) |> Result.unwrap!()

  @stop_schema NimbleOptions.new!(
                 signal: [type: :string, doc: "Signal to send, such as `\"SIGINT\"`."],
                 timeout: [
                   type: :integer,
                   doc: """
                   Seconds to wait before killing the container. With `-1`, the daemon waits forever. \
                   The default is set when creating the container, usually 10.
                   """
                 ]
               )

  @doc """
  Stops a container.

  Sends a signal, and kills the container if it does not stop in time. Blocks until it has stopped.
  Returns `:ok` if the container is already stopped.

  ## Options

  #{NimbleOptions.docs(@stop_schema)}

  ## Examples

      :ok = DockerElixir.Container.stop(client, "web", timeout: 5)

  """
  @doc since: "0.1.0"
  @spec stop(Client.t(), String.t(), keyword) :: :ok | {:error, DockerElixir.error()}
  def stop(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @stop_schema)

    client
    |> Request.new(:post, ["containers", id, "stop"])
    |> Request.put_query(signal: opts[:signal], t: opts[:timeout])
    |> Request.extend_receive_timeout(opts[:timeout])
    |> Request.run()
  end

  @doc "Same as `stop/3`, but raises on error."
  @doc since: "0.1.0"
  @spec stop!(Client.t(), String.t(), keyword) :: :ok
  def stop!(client, id, opts \\ []), do: client |> stop(id, opts) |> Result.unwrap!()

  @doc """
  Stops a container and starts it again.

  Starts the container if it is not running.

  ## Options

  #{NimbleOptions.docs(@stop_schema)}

  ## Examples

      :ok = DockerElixir.Container.restart(client, "web")

  """
  @doc since: "0.1.0"
  @spec restart(Client.t(), String.t(), keyword) :: :ok | {:error, DockerElixir.error()}
  def restart(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @stop_schema)

    client
    |> Request.new(:post, ["containers", id, "restart"])
    |> Request.put_query(signal: opts[:signal], t: opts[:timeout])
    |> Request.extend_receive_timeout(opts[:timeout])
    |> Request.run()
  end

  @doc "Same as `restart/3`, but raises on error."
  @doc since: "0.1.0"
  @spec restart!(Client.t(), String.t(), keyword) :: :ok
  def restart!(client, id, opts \\ []), do: client |> restart(id, opts) |> Result.unwrap!()

  @kill_schema NimbleOptions.new!(
                 signal: [
                   type: :string,
                   doc:
                     "Signal to send, such as `\"SIGHUP\"`. The daemon defaults to `\"SIGKILL\"`."
                 ]
               )

  @doc """
  Sends a signal to a container, which kills it by default.

  Returns an error with the reason `:conflict` if the container is not running.

  ## Options

  #{NimbleOptions.docs(@kill_schema)}

  ## Examples

      :ok = DockerElixir.Container.kill(client, "web", signal: "SIGHUP")

  """
  @doc since: "0.1.0"
  @spec kill(Client.t(), String.t(), keyword) :: :ok | {:error, DockerElixir.error()}
  def kill(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @kill_schema)

    client
    |> Request.new(:post, ["containers", id, "kill"])
    |> Request.put_query(signal: opts[:signal])
    |> Request.run()
  end

  @doc "Same as `kill/3`, but raises on error."
  @doc since: "0.1.0"
  @spec kill!(Client.t(), String.t(), keyword) :: :ok
  def kill!(client, id, opts \\ []), do: client |> kill(id, opts) |> Result.unwrap!()

  @doc """
  Changes the resource limits and the restart policy of a container.

  `config` is the request body from the API reference. Only the given settings change. Returns a map
  with `"Warnings"`.

  ## Examples

      config = %{"Memory" => 512 * 1024 * 1024, "RestartPolicy" => %{"Name" => "always"}}
      {:ok, _warnings} = DockerElixir.Container.update(client, "web", config)

  """
  @doc since: "0.1.0"
  @spec update(Client.t(), String.t(), DockerElixir.json()) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def update(%Client{} = client, id, %{} = config) when is_binary(id) do
    client
    |> Request.new(:post, ["containers", id, "update"])
    |> Request.put_json(config)
    |> Request.run_json()
  end

  @doc "Same as `update/3`, but raises on error."
  @doc since: "0.1.0"
  @spec update!(Client.t(), String.t(), DockerElixir.json()) :: DockerElixir.json()
  def update!(client, id, config), do: client |> update(id, config) |> Result.unwrap!()

  @doc """
  Renames a container.

  Returns an error with the reason `:conflict` if the name is taken.

  ## Examples

      :ok = DockerElixir.Container.rename(client, "web", "web-old")

  """
  @doc since: "0.1.0"
  @spec rename(Client.t(), String.t(), String.t()) :: :ok | {:error, DockerElixir.error()}
  def rename(%Client{} = client, id, name) when is_binary(id) and is_binary(name) do
    client
    |> Request.new(:post, ["containers", id, "rename"])
    |> Request.put_query(name: name)
    |> Request.run()
  end

  @doc "Same as `rename/3`, but raises on error."
  @doc since: "0.1.0"
  @spec rename!(Client.t(), String.t(), String.t()) :: :ok
  def rename!(client, id, name), do: client |> rename(id, name) |> Result.unwrap!()

  @doc """
  Freezes every process in a container.

  The processes do not notice, unlike with a signal. Continue them with `unpause/2`.

  ## Examples

      :ok = DockerElixir.Container.pause(client, "web")

  """
  @doc since: "0.1.0"
  @spec pause(Client.t(), String.t()) :: :ok | {:error, DockerElixir.error()}
  def pause(%Client{} = client, id) when is_binary(id) do
    client |> Request.new(:post, ["containers", id, "pause"]) |> Request.run()
  end

  @doc "Same as `pause/2`, but raises on error."
  @doc since: "0.1.0"
  @spec pause!(Client.t(), String.t()) :: :ok
  def pause!(client, id), do: client |> pause(id) |> Result.unwrap!()

  @doc """
  Continues a container that was frozen with `pause/2`.

  ## Examples

      :ok = DockerElixir.Container.unpause(client, "web")

  """
  @doc since: "0.1.0"
  @spec unpause(Client.t(), String.t()) :: :ok | {:error, DockerElixir.error()}
  def unpause(%Client{} = client, id) when is_binary(id) do
    client |> Request.new(:post, ["containers", id, "unpause"]) |> Request.run()
  end

  @doc "Same as `unpause/2`, but raises on error."
  @doc since: "0.1.0"
  @spec unpause!(Client.t(), String.t()) :: :ok
  def unpause!(client, id), do: client |> unpause(id) |> Result.unwrap!()

  @attach_schema NimbleOptions.new!(
                   detach_keys: [type: :string, doc: @detach_keys_doc],
                   logs: [
                     type: :boolean,
                     doc: "Start with the output from before the call."
                   ],
                   stderr: [type: :boolean, default: true, doc: "Attach to stderr."],
                   stdin: [
                     type: :boolean,
                     default: false,
                     doc: "Attach to stdin. The container needs `\"OpenStdin\" => true`."
                   ],
                   stdout: [type: :boolean, default: true, doc: "Attach to stdout."]
                 )

  @doc """
  Connects to the main process of a container.

  Returns a `DockerElixir.Session` to read its output and to send it input. Attach before starting
  the container to not miss anything.

  The session belongs to the calling process. Closing it does not stop the container, but a container
  that was created with `"StdinOnce" => true` sees the end of its input.

  ## Options

  #{NimbleOptions.docs(@attach_schema)}

  ## Examples

      config = %{"Image" => "alpine", "Cmd" => ["cat"], "OpenStdin" => true, "StdinOnce" => true}
      {:ok, %{"Id" => id}} = DockerElixir.Container.create(client, config)

      {:ok, session} = DockerElixir.Container.attach(client, id, stdin: true)
      :ok = DockerElixir.Container.start(client, id)
      :ok = DockerElixir.Session.write(session, "hello")
      :ok = DockerElixir.Session.close_write(session)
      [stdout: "hello"] = session |> DockerElixir.Session.stream!() |> Enum.to_list()

  """
  @doc since: "0.1.0"
  @spec attach(Client.t(), String.t(), keyword) ::
          {:ok, Session.t()} | {:error, DockerElixir.error()}
  def attach(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @attach_schema)

    request =
      client
      |> Request.new(:post, ["containers", id, "attach"])
      |> Request.put_query(stream: true, detachKeys: opts[:detach_keys])
      |> Request.put_query(Keyword.take(opts, [:logs, :stderr, :stdin, :stdout]))

    with {:ok, reader} <- Request.hijack(request), do: {:ok, Session.new(reader)}
  end

  @doc "Same as `attach/3`, but raises on error."
  @doc since: "0.1.0"
  @spec attach!(Client.t(), String.t(), keyword) :: Session.t()
  def attach!(client, id, opts \\ []), do: client |> attach(id, opts) |> Result.unwrap!()

  @wait_schema NimbleOptions.new!(
                 condition: [
                   type: {:in, [:next_exit, :not_running, :removed]},
                   doc: """
                   What to wait for. `:not_running` returns at once if the container is not running, \
                   which includes one that was never started. `:next_exit` waits for the next time it \
                   stops. The default is `:not_running`.
                   """
                 ]
               )

  @doc """
  Waits until a container stops.

  **Blocks for as long as the container runs.** Returns a map with the exit code as `"StatusCode"`. A
  non-zero exit code is not an error here.

  ## Options

  #{NimbleOptions.docs(@wait_schema)}

  ## Examples

      {:ok, %{"StatusCode" => 0}} = DockerElixir.Container.wait(client, "job")

  """
  @doc since: "0.1.0"
  @spec wait(Client.t(), String.t(), keyword) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def wait(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @wait_schema)

    client
    |> Request.new(:post, ["containers", id, "wait"])
    |> Request.put_query(condition: condition_name(opts[:condition]))
    |> Request.put_receive_timeout(:infinity)
    |> Request.run_json()
  end

  @doc "Same as `wait/3`, but raises on error."
  @doc since: "0.1.0"
  @spec wait!(Client.t(), String.t(), keyword) :: DockerElixir.json()
  def wait!(client, id, opts \\ []), do: client |> wait(id, opts) |> Result.unwrap!()

  defp condition_name(nil), do: nil
  defp condition_name(:next_exit), do: "next-exit"
  defp condition_name(:not_running), do: "not-running"
  defp condition_name(:removed), do: "removed"

  @delete_schema NimbleOptions.new!(
                   force: [type: :boolean, doc: "Kill the container first if it is running."],
                   link: [
                     type: :boolean,
                     doc: "Remove the link with this name instead of the container."
                   ],
                   volumes: [
                     type: :boolean,
                     doc: "Also delete the anonymous volumes of the container."
                   ]
                 )

  @doc """
  Deletes a container.

  **Everything the container wrote outside of volumes is lost**, and so are its logs. Returns an error
  with the reason `:conflict` if the container is running, unless `:force` is set.

  ## Options

  #{NimbleOptions.docs(@delete_schema)}

  ## Examples

      :ok = DockerElixir.Container.delete(client, "web", force: true)

  """
  @doc since: "0.1.0"
  @spec delete(Client.t(), String.t(), keyword) :: :ok | {:error, DockerElixir.error()}
  def delete(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @delete_schema)

    client
    |> Request.new(:delete, ["containers", id])
    |> Request.put_query(force: opts[:force], link: opts[:link], v: opts[:volumes])
    |> Request.run()
  end

  @doc "Same as `delete/3`, but raises on error."
  @doc since: "0.1.0"
  @spec delete!(Client.t(), String.t(), keyword) :: :ok
  def delete!(client, id, opts \\ []), do: client |> delete(id, opts) |> Result.unwrap!()

  @doc """
  Returns information about a file or directory in a container.

  Returns a map with `"name"`, `"size"`, `"mode"`, `"mtime"` and `"linkTarget"`. The mode is a number
  in the format of Go's `os.FileMode`.

  ## Examples

      {:ok, %{"size" => size}} =
        DockerElixir.Container.archive_info(client, "web", "/etc/hostname")

  """
  @doc since: "0.1.0"
  @spec archive_info(Client.t(), String.t(), Path.t()) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def archive_info(%Client{} = client, id, path) when is_binary(id) do
    request =
      client |> Request.new(:head, ["containers", id, "archive"]) |> Request.put_query(path: path)

    with {:ok, headers} <- Request.run_headers(request) do
      {:ok,
       headers |> Map.fetch!("x-docker-container-path-stat") |> Base.decode64!() |> JSON.decode!()}
    end
  end

  @doc "Same as `archive_info/3`, but raises on error."
  @doc since: "0.1.0"
  @spec archive_info!(Client.t(), String.t(), Path.t()) :: DockerElixir.json()
  def archive_info!(client, id, path), do: client |> archive_info(id, path) |> Result.unwrap!()

  @doc """
  Copies a file or directory out of a container, as a tar archive.

  The archive is loaded into memory. Use `stream_archive!/3` for large files. The container does not
  have to be running.

  ## Examples

      {:ok, tar} = DockerElixir.Container.archive(client, "web", "/etc/nginx/nginx.conf")
      {:ok, [{~c"nginx.conf", contents}]} = :erl_tar.extract({:binary, tar}, [:memory])

  """
  @doc since: "0.1.0"
  @spec archive(Client.t(), String.t(), Path.t()) ::
          {:ok, binary} | {:error, DockerElixir.error()}
  def archive(%Client{} = client, id, path) when is_binary(id) do
    client |> archive_request(id, path) |> Request.collect_binary()
  end

  @doc "Same as `archive/3`, but raises on error."
  @doc since: "0.1.0"
  @spec archive!(Client.t(), String.t(), Path.t()) :: binary
  def archive!(client, id, path), do: client |> archive(id, path) |> Result.unwrap!()

  @doc """
  Streams a file or directory out of a container, as a tar archive.

  The stream raises `DockerElixir.APIError` or `DockerElixir.TransportError` on failure.

  ## Examples

      client
      |> DockerElixir.Container.stream_archive!("db", "/var/lib/postgresql/data")
      |> Stream.into(File.stream!("data.tar"))
      |> Stream.run()

  """
  @doc since: "0.1.0"
  @spec stream_archive!(Client.t(), String.t(), Path.t()) :: Enumerable.t(binary)
  def stream_archive!(%Client{} = client, id, path) when is_binary(id) do
    client |> archive_request(id, path) |> Request.stream!(:chunks)
  end

  defp archive_request(client, id, path) do
    client |> Request.new(:get, ["containers", id, "archive"]) |> Request.put_query(path: path)
  end

  @put_archive_schema NimbleOptions.new!(
                        copy_uid_gid: [
                          type: :boolean,
                          doc: "Set the owner of the files to the user of the container."
                        ],
                        no_overwrite_dir_non_dir: [
                          type: :boolean,
                          doc: """
                          Fail instead of replacing a directory with something else, or the other \
                          way round.
                          """
                        ]
                      )

  @doc """
  Copies files into a container, from a tar archive.

  `path` is the directory to extract to. It has to exist. **Existing files are overwritten.** The
  archive may be compressed with gzip, bzip2, xz or zstd.

  ## Options

  #{NimbleOptions.docs(@put_archive_schema)}

  ## Examples

      :ok = :erl_tar.create("site.tar", [{~c"index.html", "<h1>Hello</h1>"}])
      tar = File.stream!("site.tar", 65_536)
      :ok = DockerElixir.Container.put_archive(client, "web", "/usr/share/nginx/html", tar)

  """
  @doc since: "0.1.0"
  @spec put_archive(Client.t(), String.t(), Path.t(), DockerElixir.body(), keyword) ::
          :ok | {:error, DockerElixir.error()}
  def put_archive(%Client{} = client, id, path, tar, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @put_archive_schema)

    client
    |> Request.new(:put, ["containers", id, "archive"])
    |> Request.put_query(
      path: path,
      copyUIDGID: opts[:copy_uid_gid],
      noOverwriteDirNonDir: opts[:no_overwrite_dir_non_dir]
    )
    |> Request.put_upload(tar)
    |> Request.run()
  end

  @doc "Same as `put_archive/5`, but raises on error."
  @doc since: "0.1.0"
  @spec put_archive!(Client.t(), String.t(), Path.t(), DockerElixir.body(), keyword) :: :ok
  def put_archive!(client, id, path, tar, opts \\ []) do
    client |> put_archive(id, path, tar, opts) |> Result.unwrap!()
  end

  @prune_schema NimbleOptions.new!(
                  filters:
                    Options.filters(
                      "Only delete matching containers. Supports `:until` and `:label`, and " <>
                        "`\"label!\"` for containers without a label."
                    )
                )

  @doc """
  Deletes all stopped containers.

  **This deletes every container that is not running**, whoever created it, unless `:filters` limits
  it. Returns a map with `"ContainersDeleted"`, which is `nil` if there were none, and
  `"SpaceReclaimed"` in bytes.

  ## Options

  #{NimbleOptions.docs(@prune_schema)}

  ## Examples

      {:ok, %{"SpaceReclaimed" => bytes}} =
        DockerElixir.Container.prune(client, filters: [label: "app=web", until: "24h"])

  """
  @doc since: "0.1.0"
  @spec prune(Client.t(), keyword) :: {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def prune(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @prune_schema)

    client
    |> Request.new(:post, ["containers", "prune"])
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.run_json()
  end

  @doc "Same as `prune/2`, but raises on error."
  @doc since: "0.1.0"
  @spec prune!(Client.t(), keyword) :: DockerElixir.json()
  def prune!(client, opts \\ []), do: client |> prune(opts) |> Result.unwrap!()
end
