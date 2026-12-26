defmodule DockerElixir.Task do
  @moduledoc """
  Look into the tasks of a swarm.

  A task is one container of a service, on one node. Tasks are never restarted. A new one takes the
  place of one that failed. Only works on a manager node, and returns an error with the reason
  `:unavailable` elsewhere.
  """

  import Kernel, except: [inspect: 2]

  alias DockerElixir.Client
  alias DockerElixir.Logs
  alias DockerElixir.Options
  alias DockerElixir.Request
  alias DockerElixir.Result

  @list_schema NimbleOptions.new!(
                 filters:
                   Options.filters("""
                   Only return matching tasks, such as \
                   `%{"service" => "web", "desired-state" => "running"}`.
                   """)
               )

  @doc """
  Lists tasks, including ones that have ended.

  ## Options

  #{NimbleOptions.docs(@list_schema)}

  ## Examples

      {:ok, tasks} = DockerElixir.Task.list(client, filters: [service: "web"])

  """
  @doc since: "0.1.0"
  @spec list(Client.t(), keyword) ::
          {:ok, [DockerElixir.json()]} | {:error, DockerElixir.error()}
  def list(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @list_schema)

    client
    |> Request.new(:get, ["tasks"])
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.run_list()
  end

  @doc "Same as `list/2`, but raises on error."
  @doc since: "0.1.0"
  @spec list!(Client.t(), keyword) :: [DockerElixir.json()]
  def list!(client, opts \\ []), do: client |> list(opts) |> Result.unwrap!()

  @doc """
  Returns everything the swarm knows about a task.

  ## Examples

      {:ok, %{"Status" => %{"State" => "running"}}} = DockerElixir.Task.inspect(client, id)

  """
  @doc since: "0.1.0"
  @spec inspect(Client.t(), String.t()) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def inspect(%Client{} = client, id) when is_binary(id) do
    client |> Request.new(:get, ["tasks", id]) |> Request.run_json()
  end

  @doc "Same as `inspect/2`, but raises on error."
  @doc since: "0.1.0"
  @spec inspect!(Client.t(), String.t()) :: DockerElixir.json()
  def inspect!(client, id), do: client |> inspect(id) |> Result.unwrap!()

  @logs_options Logs.options(Logs.details_option())
  @logs_schema NimbleOptions.new!(@logs_options)

  @doc """
  Returns what the container of a task has written so far.

  See `DockerElixir.Container.logs/3` for the format and the limits.

  ## Options

  #{NimbleOptions.docs(@logs_schema)}

  ## Examples

      {:ok, frames} = DockerElixir.Task.logs(client, id, tail: 100)

  """
  @doc since: "0.1.0"
  @spec logs(Client.t(), String.t(), keyword) ::
          {:ok, [DockerElixir.frame()]} | {:error, DockerElixir.error()}
  def logs(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @logs_schema)
    client |> Logs.request(["tasks", id, "logs"], opts) |> Request.collect(:frames)
  end

  @doc "Same as `logs/3`, but raises on error."
  @doc since: "0.1.0"
  @spec logs!(Client.t(), String.t(), keyword) :: [DockerElixir.frame()]
  def logs!(client, id, opts \\ []), do: client |> logs(id, opts) |> Result.unwrap!()

  @stream_logs_schema NimbleOptions.new!(
                        Logs.follow_option("Wait for new output until the task ends.") ++
                          @logs_options
                      )

  @doc """
  Streams the output of the container of a task.

  With `follow: true`, **the stream lasts as long as the task runs**, and blocks while nothing is
  written. The stream raises `DockerElixir.APIError` or `DockerElixir.TransportError` on failure.

  ## Options

  #{NimbleOptions.docs(@stream_logs_schema)}

  ## Examples

      client
      |> DockerElixir.Task.stream_logs!(id, follow: true)
      |> Enum.each(fn {_stream, data} -> IO.write(data) end)

  """
  @doc since: "0.1.0"
  @spec stream_logs!(Client.t(), String.t(), keyword) :: Enumerable.t(DockerElixir.frame())
  def stream_logs!(%Client{} = client, id, opts \\ []) when is_binary(id) do
    opts = NimbleOptions.validate!(opts, @stream_logs_schema)
    client |> Logs.request(["tasks", id, "logs"], opts) |> Request.stream!(:frames)
  end
end
