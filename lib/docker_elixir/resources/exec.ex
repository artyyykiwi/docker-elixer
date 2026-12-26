defmodule DockerElixir.Exec do
  @moduledoc """
  Run commands in containers that are already running.

  This takes two steps: `create/3` describes the command, and `start/3` runs it.

      {:ok, %{"Id" => id}} =
        DockerElixir.Exec.create(client, "db", %{
          "AttachStdout" => true,
          "AttachStderr" => true,
          "Cmd" => ["pg_isready"]
        })

      {:ok, session} = DockerElixir.Exec.start(client, id)
      output = session |> DockerElixir.Session.stream!() |> Enum.to_list()
      {:ok, %{"ExitCode" => 0}} = DockerElixir.Exec.inspect(client, id)

  To run a command in a new container, use `DockerElixir.run/3`.
  """

  import Kernel, except: [inspect: 2]

  alias DockerElixir.Client
  alias DockerElixir.Request
  alias DockerElixir.Result
  alias DockerElixir.Session

  @doc """
  Prepares a command to run in a container.

  `config` is the request body from the API reference. Set `"Cmd"`, and `"AttachStdin"`,
  `"AttachStdout"` and `"AttachStderr"` for the streams to connect. **Without them, the output is
  lost.**

  Returns a map with the `"Id"` to pass to `start/3`, or an error with the reason `:conflict` if the
  container is not running.

  ## Examples

      config = %{
        "AttachStdout" => true,
        "Cmd" => ["printenv", "GREETING"],
        "Env" => ["GREETING=hello"],
        "User" => "nobody"
      }

      {:ok, %{"Id" => id}} = DockerElixir.Exec.create(client, "web", config)

  """
  @doc since: "0.1.0"
  @spec create(Client.t(), String.t(), DockerElixir.json()) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def create(%Client{} = client, container, %{} = config) when is_binary(container) do
    client
    |> Request.new(:post, ["containers", container, "exec"])
    |> Request.put_json(config)
    |> Request.run_json()
  end

  @doc "Same as `create/3`, but raises on error."
  @doc since: "0.1.0"
  @spec create!(Client.t(), String.t(), DockerElixir.json()) :: DockerElixir.json()
  def create!(client, container, config) do
    client |> create(container, config) |> Result.unwrap!()
  end

  @start_schema NimbleOptions.new!(
                  console_size: [
                    type: {:tuple, [:non_neg_integer, :non_neg_integer]},
                    doc: "Size of the terminal as `{height, width}`. Needs `:tty`."
                  ],
                  tty: [
                    type: :boolean,
                    default: false,
                    doc: "Use a terminal. Has to match `\"Tty\"` in the call to `create/3`."
                  ]
                )

  @doc """
  Runs a command and connects to it.

  Returns a `DockerElixir.Session` to read the output and to send input. The command has ended when
  the output has. `inspect/2` returns the exit code after that.

  A command that cannot be run, for example because it does not exist, is not an error here. The
  message is part of the output, and the exit code is 126 or 127.

  Each command can only be started once.

  ## Options

  #{NimbleOptions.docs(@start_schema)}

  ## Examples

      {:ok, session} = DockerElixir.Exec.start(client, id)

      session
      |> DockerElixir.Session.stream!()
      |> Enum.each(fn {_stream, data} -> IO.write(data) end)

  """
  @doc since: "0.1.0"
  @spec start(Client.t(), String.t(), keyword) ::
          {:ok, Session.t()} | {:error, DockerElixir.error()}
  def start(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @start_schema)
    body = put_console_size(%{"Detach" => false, "Tty" => opts[:tty]}, opts[:console_size])
    request = client |> Request.new(:post, ["exec", id, "start"]) |> Request.put_json(body)

    with {:ok, reader} <- Request.hijack(request), do: {:ok, Session.new(reader)}
  end

  @doc "Same as `start/3`, but raises on error."
  @doc since: "0.1.0"
  @spec start!(Client.t(), String.t(), keyword) :: Session.t()
  def start!(client, id, opts \\ []), do: client |> start(id, opts) |> Result.unwrap!()

  defp put_console_size(body, nil), do: body

  defp put_console_size(body, {height, width}) do
    Map.put(body, "ConsoleSize", [height, width])
  end

  @doc """
  Runs a command in the background.

  Returns as soon as the command has started. Its output is lost. `inspect/2` says whether it is still
  running.

  ## Examples

      :ok = DockerElixir.Exec.start_detached(client, id)

  """
  @doc since: "0.1.0"
  @spec start_detached(Client.t(), String.t()) :: :ok | {:error, DockerElixir.error()}
  def start_detached(%Client{} = client, id) when is_binary(id) do
    client
    |> Request.new(:post, ["exec", id, "start"])
    |> Request.put_json(%{"Detach" => true})
    |> Request.run()
  end

  @doc "Same as `start_detached/2`, but raises on error."
  @doc since: "0.1.0"
  @spec start_detached!(Client.t(), String.t()) :: :ok
  def start_detached!(client, id), do: client |> start_detached(id) |> Result.unwrap!()

  @resize_schema NimbleOptions.new!(
                   height: [type: :non_neg_integer, required: true, doc: "Number of rows."],
                   width: [type: :non_neg_integer, required: true, doc: "Number of columns."]
                 )

  @doc """
  Changes the size of the terminal of a running command.

  Only works for commands that were created and started with a terminal.

  ## Options

  #{NimbleOptions.docs(@resize_schema)}

  ## Examples

      :ok = DockerElixir.Exec.resize(client, id, height: 40, width: 120)

  """
  @doc since: "0.1.0"
  @spec resize(Client.t(), String.t(), keyword) :: :ok | {:error, DockerElixir.error()}
  def resize(%Client{} = client, id, opts) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @resize_schema)

    client
    |> Request.new(:post, ["exec", id, "resize"])
    |> Request.put_query(h: opts[:height], w: opts[:width])
    |> Request.run()
  end

  @doc "Same as `resize/3`, but raises on error."
  @doc since: "0.1.0"
  @spec resize!(Client.t(), String.t(), keyword) :: :ok
  def resize!(client, id, opts), do: client |> resize(id, opts) |> Result.unwrap!()

  @doc """
  Returns the state of a command.

  `"Running"` says whether it still runs, and `"ExitCode"` is `nil` until it has ended.

  ## Examples

      {:ok, %{"Running" => false, "ExitCode" => 0}} = DockerElixir.Exec.inspect(client, id)

  """
  @doc since: "0.1.0"
  @spec inspect(Client.t(), String.t()) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def inspect(%Client{} = client, id) when is_binary(id) do
    client |> Request.new(:get, ["exec", id, "json"]) |> Request.run_json()
  end

  @doc "Same as `inspect/2`, but raises on error."
  @doc since: "0.1.0"
  @spec inspect!(Client.t(), String.t()) :: DockerElixir.json()
  def inspect!(client, id), do: client |> inspect(id) |> Result.unwrap!()
end
