defmodule DockerElixir.Session do
  @moduledoc """
  A two-way connection to a process in a container.

  `DockerElixir.Container.attach/3` and `DockerElixir.Exec.start/3` return one. Read the output with
  `stream!/1` or `recv/2`, and send input with `write/2`.

      {:ok, %{"Id" => id}} =
        DockerElixir.Exec.create(client, "web", %{
          "AttachStdin" => true,
          "AttachStdout" => true,
          "Cmd" => ["wc", "-c"]
        })

      {:ok, session} = DockerElixir.Exec.start(client, id)
      :ok = DockerElixir.Session.write(session, "hello")
      :ok = DockerElixir.Session.close_write(session)
      [stdout: "5\\n"] = session |> DockerElixir.Session.stream!() |> Enum.to_list()

  ## Ownership

  The connection belongs to the process that opened it, and closes when that process ends. Other
  processes may use it, so one can write while another one reads. Only one process may read.

  Close the session with `close/1` when it is no longer needed. `stream!/1` does it by itself.

  A session is a value. `recv/2` returns an updated one, which has to be used for the next call.
  """

  alias DockerElixir.Result
  alias DockerElixir.Stream.Reader
  alias DockerElixir.Transport

  # The reader can hold output that was received but not read yet.
  @derive {Inspect, only: []}
  @enforce_keys [:reader]
  defstruct [:reader]

  @typedoc "An open session. The fields are private."
  @opaque t :: %__MODULE__{reader: Reader.t()}

  @doc false
  @spec new(Reader.t()) :: t
  def new(%Reader{} = reader), do: %__MODULE__{reader: reader}

  @doc """
  Waits for output.

  Returns at least one frame, or `:eof` when the process has closed its output. After an error with
  the reason `:timeout`, the same session can be used again and no output is lost.

  `timeout` is in milliseconds.

  ## Examples

      {:ok, {[stdout: "$ "], session}} = DockerElixir.Session.recv(session, 5_000)

  """
  @doc since: "0.1.0"
  @spec recv(t, timeout) ::
          {:ok, {[DockerElixir.frame(), ...] | :eof, t}} | {:error, DockerElixir.error()}
  def recv(%__MODULE__{} = session, timeout \\ :infinity) do
    case Reader.next(session.reader, timeout) do
      {:ok, frames, reader} -> {:ok, {frames, %{session | reader: reader}}}
      :done -> {:ok, {:eof, session}}
      {:error, error} -> {:error, error}
    end
  end

  @doc "Same as `recv/2`, but raises on error."
  @doc since: "0.1.0"
  @spec recv!(t, timeout) :: {[DockerElixir.frame(), ...] | :eof, t}
  def recv!(session, timeout \\ :infinity), do: session |> recv(timeout) |> Result.unwrap!()

  @doc """
  Streams the output until the process closes it, then closes the session.

  The session also closes when the enumeration stops early or raises, so the stream can be
  enumerated only once. It blocks while there is no output, and raises
  `DockerElixir.TransportError` if the connection fails.

  ## Examples

      session
      |> DockerElixir.Session.stream!()
      |> Enum.each(fn {_stream, data} -> IO.write(data) end)

  """
  @doc since: "0.1.0"
  @spec stream!(t) :: Enumerable.t(DockerElixir.frame())
  def stream!(%__MODULE__{reader: reader}), do: Reader.stream!(fn -> reader end)

  @doc """
  Sends input to the process.

  Needs a session that was opened with stdin attached. Otherwise the daemon drops the data.

  ## Examples

      :ok = DockerElixir.Session.write(session, "SELECT 1;\\n")

  """
  @doc since: "0.1.0"
  @spec write(t, iodata) :: :ok | {:error, DockerElixir.error()}
  def write(%__MODULE__{reader: reader}, data), do: Transport.write(reader.transport, data)

  @doc "Same as `write/2`, but raises on error."
  @doc since: "0.1.0"
  @spec write!(t, iodata) :: :ok
  def write!(session, data), do: session |> write(data) |> Result.unwrap!()

  @doc """
  Ends the input, and keeps reading possible.

  A process that reads until the end of its input, such as `cat` or `psql`, finishes only then.

  ## Examples

      :ok = DockerElixir.Session.close_write(session)

  """
  @doc since: "0.1.0"
  @spec close_write(t) :: :ok | {:error, DockerElixir.error()}
  def close_write(%__MODULE__{reader: reader}), do: Transport.close_write(reader.transport)

  @doc "Same as `close_write/1`, but raises on error."
  @doc since: "0.1.0"
  @spec close_write!(t) :: :ok
  def close_write!(session), do: session |> close_write() |> Result.unwrap!()

  @doc """
  Closes the session.

  This does not stop the process in the container.

  ## Examples

      :ok = DockerElixir.Session.close(session)

  """
  @doc since: "0.1.0"
  @spec close(t) :: :ok
  def close(%__MODULE__{reader: reader}), do: Reader.close(reader)
end
