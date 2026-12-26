defmodule DockerElixir do
  @moduledoc """
  A client for the Docker Engine API.

  This is a community project. It is not affiliated with Docker, Inc.

      {:ok, client} = DockerElixir.connect()
      {:ok, %{stdout: "hello\\n"}} = DockerElixir.run(client, %{"Image" => "alpine", "Cmd" => ["echo", "hello"]})

  ## Finding your way

  Each kind of Docker object has a module, such as `DockerElixir.Container` and `DockerElixir.Image`. Their functions
  map one-to-one to operations of the [Engine API](https://docs.docker.com/reference/api/engine/). This module holds
  `connect/1` and `run/3`, which combines several of them.

  ## Data

  Docker's JSON is passed through unchanged in both directions: maps with string keys, named as in the API reference.
  Only options are Elixir keywords. Misspelled options raise, misspelled map keys are ignored by the daemon.

  ## Results

  Functions return `{:ok, value}`, `:ok` or `{:error, exception}`. Each has a variant that ends in `!` and raises the
  exception instead. See `t:error/0` for the exceptions.

  Functions named `stream_*!` return a lazy stream. The request runs when the stream is enumerated, and the connection
  closes when the enumeration ends for any reason.

  ## Processes

  The library starts no processes. Every call runs in the calling process and blocks it until the daemon answers. Use
  `Task` or a process of your own to do several things at once.
  """

  alias DockerElixir.APIError
  alias DockerElixir.Client
  alias DockerElixir.Config
  alias DockerElixir.ConfigError
  alias DockerElixir.Container
  alias DockerElixir.ContainerExitError
  alias DockerElixir.Image
  alias DockerElixir.Options
  alias DockerElixir.Result
  alias DockerElixir.TransportError
  alias DockerElixir.VersionError

  @min_version {1, 44}
  @max_version {1, 57}

  @typedoc """
  Credentials for a registry, with the keys that Docker uses.

  Either `"username"`, `"password"` and `"serveraddress"`, or an `"identitytoken"` from `DockerElixir.System.auth/2`.
  """
  @type auth :: %{optional(String.t()) => String.t()}

  @typedoc """
  Data to send to the daemon, such as a tar archive.

  Use an enumerable, such as `File.stream!("image.tar", 65_536)`, for data that should not be loaded into memory. A list
  is always treated as iodata.
  """
  @type body :: iodata | Enumerable.t()

  @typedoc "Any error that a function can return or raise."
  @type error ::
          APIError.t()
          | ConfigError.t()
          | ContainerExitError.t()
          | TransportError.t()
          | VersionError.t()

  @typedoc """
  Conditions for a list, prune or event call.

  Each name takes one value or a list of them: `[status: ["created", "exited"], label: "app=web"]`. Values can be
  strings, atoms, integers and booleans. The filters that an operation supports are listed in the API reference.
  """
  @type filters ::
          %{optional(atom | String.t()) => filter_value | [filter_value]}
          | [{atom | String.t(), filter_value | [filter_value]}]

  @typedoc "One value of a filter."
  @type filter_value :: String.t() | atom | integer

  @typedoc """
  A piece of output.

  Pieces follow the writes of the process, not its lines. The output of a container or an exec with a TTY is always
  `:stdout`, because the terminal merges both streams.
  """
  @type frame :: {:stdin | :stdout | :stderr, binary}

  @typedoc "A JSON object as Docker sends or expects it."
  @type json :: %{optional(String.t()) => term}

  @typedoc ~S'An OCI platform, such as `%{"os" => "linux", "architecture" => "arm64", "variant" => "v8"}`.'
  @type platform :: %{optional(String.t()) => String.t()}

  @typedoc "A point in time, as Unix seconds or a `DateTime`."
  @type timestamp :: integer | DateTime.t()

  @connect_schema NimbleOptions.new!(
                    host: [
                      type: :string,
                      doc: """
                      Address of the daemon, such as `"unix:///var/run/docker.sock"` or `"tcp://10.0.0.5:2376"`. \
                      The port defaults to 2376 with TLS and to 2375 without.
                      """
                    ],
                    context: [
                      type: :string,
                      doc:
                        "Name of a Docker context, as listed by `docker context ls`. Cannot be used with `:host`."
                    ],
                    tls: [
                      type: :keyword_list,
                      redact: true,
                      doc: """
                      Connect with TLS. An empty list verifies the daemon against the certificates of the operating \
                      system. Replaces any TLS settings from the environment or the context.
                      """,
                      keys: [
                        cacertfile: [
                          type: :string,
                          doc: "File with the certificate authorities to trust."
                        ],
                        certfile: [type: :string, doc: "File with the client certificate."],
                        keyfile: [
                          type: :string,
                          redact: true,
                          doc: "File with the key of the client certificate."
                        ],
                        verify: [
                          type: :boolean,
                          doc: """
                          Whether to verify the certificate of the daemon. The default is `true`. With `false`, anyone \
                          on the network path can take over the connection.
                          """
                        ]
                      ]
                    ],
                    api_version: [
                      type: :string,
                      doc:
                        "API version to use, such as `\"1.51\"`. Skips negotiation, so no request is sent."
                    ],
                    connect_timeout: [
                      type: :timeout,
                      default: 5_000,
                      doc: "Milliseconds to wait for a connection."
                    ],
                    receive_timeout: [
                      type: :timeout,
                      default: 60_000,
                      doc:
                        "Milliseconds to wait for the next piece of a response. See `DockerElixir.Client`."
                    ]
                  )

  @doc """
  Finds the daemon and agrees on an API version with it.

  The first of these that is set decides where to connect:

    1. the `:host` or `:context` option
    2. the `DOCKER_HOST` environment variable
    3. the `DOCKER_CONTEXT` environment variable
    4. the current context of the Docker CLI
    5. the socket at `/var/run/docker.sock`

  `DOCKER_TLS_VERIFY` and `DOCKER_CERT_PATH` turn on TLS for TCP hosts. If either is set, the daemon is always verified,
  unlike with some other clients that skip it when only `DOCKER_CERT_PATH` is set. Hosts that start with `ssh://` are not
  supported yet.

  The client uses the highest API version that both sides support, from 1.44 (Docker 25) to 1.57. A daemon that is too old
  gives a `DockerElixir.VersionError`.

  ## Options

  #{NimbleOptions.docs(@connect_schema)}

  ## Examples

      {:ok, client} = DockerElixir.connect()

      {:ok, client} =
        DockerElixir.connect(
          host: "tcp://docker.example.com:2376",
          tls: [cacertfile: "ca.pem", certfile: "cert.pem", keyfile: "key.pem"]
        )

  """
  @doc since: "0.1.0"
  @spec connect(keyword) :: {:ok, Client.t()} | {:error, error}
  def connect(opts \\ []) do
    opts = NimbleOptions.validate!(opts, @connect_schema)

    if opts[:host] && opts[:context] do
      raise ArgumentError, "the :host and :context options cannot be used together"
    end

    with {:ok, {endpoint, tls}} <- Config.locate(opts, System.get_env()) do
      put_api_version(
        %Client{
          connect_timeout: opts[:connect_timeout],
          endpoint: endpoint,
          receive_timeout: opts[:receive_timeout],
          tls: tls
        },
        opts[:api_version] || System.get_env("DOCKER_API_VERSION", "")
      )
    end
  end

  @doc "Same as `connect/1`, but raises on error."
  @doc since: "0.1.0"
  @spec connect!(keyword) :: Client.t()
  def connect!(opts \\ []), do: opts |> connect() |> Result.unwrap!()

  defp put_api_version(client, "") do
    with {:ok, headers} <- DockerElixir.System.ping(client),
         {:ok, version} <- parse_daemon_version(headers["Api-Version"]) do
      if version < @min_version do
        version_error(
          version,
          "the daemon only supports Docker API #{Client.format_version(version)}"
        )
      else
        {:ok, %{client | api_version: min(version, @max_version)}}
      end
    end
  end

  defp put_api_version(client, requested) do
    case Client.parse_version(requested) do
      {:ok, version} when version >= @min_version and version <= @max_version ->
        {:ok, %{client | api_version: version}}

      {:ok, version} ->
        version_error(version, "Docker API #{requested} is not supported")

      :error ->
        {:error,
         %ConfigError{
           message: "invalid API version #{inspect(requested)}, expected one like \"1.51\""
         }}
    end
  end

  # Only servers that are not Docker leave the header out.
  defp parse_daemon_version(nil),
    do: {:error, %ConfigError{message: "the server did not send its API version"}}

  defp parse_daemon_version(version) do
    with :error <- Client.parse_version(version) do
      {:error,
       %ConfigError{message: "the server sent an invalid API version: #{inspect(version)}"}}
    end
  end

  defp version_error(version, problem) do
    required = Client.format_version(@min_version)

    message =
      "#{problem}, docker_elixir needs #{required} to #{Client.format_version(@max_version)}"

    {:error,
     %VersionError{message: message, required: required, version: Client.format_version(version)}}
  end

  @run_schema NimbleOptions.new!(
                auth:
                  Options.auth("Credentials for the registry, if the image has to be pulled."),
                name: [type: :string, doc: "Name of the container. The default is a random one."],
                platform: [
                  type: :string,
                  doc: "Platform of the image to use, such as `\"linux/arm64\"`."
                ]
              )

  @typedoc "Everything a container wrote."
  @type output :: %{stderr: binary, stdout: binary}

  @doc """
  Runs a container until it ends, and returns what it wrote.

  `config` is the same as for `DockerElixir.Container.create/3`, and `"Image"` is required. The image is
  pulled if it is not there. The container and its anonymous volumes are deleted afterwards, also if
  something fails.

  A non-zero exit code gives a `DockerElixir.ContainerExitError`, which holds the output.

  **Blocks for as long as the container runs**, so do not use it for servers or for containers that
  wait for input. The output is collected in memory. If the calling process is killed meanwhile, the
  container stays.

  Use the functions of `DockerElixir.Container` for more control.

  ## Options

  #{NimbleOptions.docs(@run_schema)}

  ## Examples

      {:ok, %{stdout: "hello\\n", stderr: ""}} =
        DockerElixir.run(client, %{"Image" => "alpine", "Cmd" => ["echo", "hello"]})

      {:error, %DockerElixir.ContainerExitError{exit_code: 2, stderr: message}} =
        DockerElixir.run(client, %{"Image" => "alpine", "Cmd" => ["ls", "/nope"]})

  """
  @doc since: "0.1.0"
  @spec run(Client.t(), json, keyword) :: {:ok, output} | {:error, error}
  def run(%Client{} = client, %{"Image" => _image} = config, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @run_schema)

    with {:ok, %{"Id" => id}} <- create_or_pull(client, keep_after_exit(config), opts) do
      result = run_to_exit(client, id)
      deleted = Container.delete(client, id, force: true, volumes: true)
      with {:ok, output} <- result, :ok <- deleted, do: {:ok, output}
    end
  end

  @doc "Same as `run/3`, but raises on error."
  @doc since: "0.1.0"
  @spec run!(Client.t(), json, keyword) :: output
  def run!(client, config, opts \\ []), do: client |> run(config, opts) |> Result.unwrap!()

  # With AutoRemove, the container could be gone before its output is read. It is deleted here anyway.
  defp keep_after_exit(%{"HostConfig" => %{"AutoRemove" => true}} = config) do
    put_in(config["HostConfig"]["AutoRemove"], false)
  end

  defp keep_after_exit(config), do: config

  defp create_or_pull(client, config, opts) do
    create_opts = Keyword.take(opts, [:name, :platform])
    pull_opts = Keyword.take(opts, [:auth, :platform])

    with {:error, %APIError{reason: :not_found}} <- Container.create(client, config, create_opts),
         :ok <- Image.pull(client, config["Image"], pull_opts) do
      Container.create(client, config, create_opts)
    end
  end

  defp run_to_exit(client, id) do
    with :ok <- Container.start(client, id),
         {:ok, frames} <- follow_logs(client, id),
         {:ok, %{"StatusCode" => exit_code}} <- Container.wait(client, id) do
      output = %{stderr: join_frames(frames, :stderr), stdout: join_frames(frames, :stdout)}
      if exit_code == 0, do: {:ok, output}, else: {:error, exit_error(exit_code, output)}
    end
  end

  defp follow_logs(client, id) do
    {:ok, client |> Container.stream_logs!(id, follow: true) |> Enum.to_list()}
  rescue
    error in [APIError, TransportError] -> {:error, error}
  end

  defp exit_error(exit_code, output) do
    %ContainerExitError{exit_code: exit_code, stderr: output.stderr, stdout: output.stdout}
  end

  defp join_frames(frames, stream) do
    for {^stream, data} <- frames, into: "", do: data
  end
end
