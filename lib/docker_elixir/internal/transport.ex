defmodule DockerElixir.Transport do
  @moduledoc false

  # One connection for one request. This is the only module that calls Mint, :gen_tcp or :ssl.

  alias DockerElixir.Client
  alias DockerElixir.TransportError
  alias Mint.HTTP1

  @continue_timeout 1_000
  @upload_chunk_size 65_536

  defstruct [
    :conn,
    :endpoint,
    :error,
    :ref,
    :socket_module,
    :status,
    buffer: "",
    continue?: false,
    done?: false,
    head?: false,
    headers: []
  ]

  @typedoc """
  A request body.

  Small bodies are sent as they are. An `:upload` can be large, so it is sent in pieces, and only once the daemon agrees
  to receive it.
  """
  @type body :: nil | iodata | {:upload, iodata | Enumerable.t()}

  @type t :: %__MODULE__{
          buffer: binary,
          conn: HTTP1.t(),
          continue?: boolean,
          done?: boolean,
          endpoint: String.t(),
          error: TransportError.t() | nil,
          head?: boolean,
          headers: Mint.Types.headers(),
          ref: Mint.Types.request_ref() | nil,
          socket_module: :gen_tcp | :ssl,
          status: non_neg_integer | nil
        }

  @doc """
  Connects, sends a request and waits for the status and headers of the response.

  The caller has to call `close/1` on the result. After an error there is nothing to close.
  """
  @spec open(Client.t(), String.t(), String.t(), Mint.Types.headers(), body, timeout) ::
          {:ok, t} | {:error, TransportError.t()}
  def open(%Client{} = client, method, target, headers, body, timeout) do
    with {:ok, transport} <- connect(client) do
      close_on_failure(transport, fn ->
        exchange(transport, method, target, headers, body, timeout)
      end)
    end
  end

  @doc """
  Waits for the next piece of the response body, or of the raw stream after an upgrade.

  A timeout leaves the connection usable.
  """
  @spec read(t, timeout) :: {:ok, binary, t} | {:done, t} | {:error, TransportError.t()}
  def read(transport, timeout)

  # Holds output that arrived in the same packet as the headers, also after an upgrade.
  def read(%__MODULE__{buffer: buffer} = transport, _timeout) when buffer != "" do
    {:ok, buffer, %{transport | buffer: ""}}
  end

  def read(%__MODULE__{status: 101} = transport, timeout) do
    case transport.socket_module.recv(HTTP1.get_socket(transport.conn), 0, timeout) do
      {:ok, data} -> {:ok, data, transport}
      {:error, :closed} -> {:done, transport}
      {:error, reason} -> {:error, wrap_error(transport, %Mint.TransportError{reason: reason})}
    end
  end

  def read(%__MODULE__{error: error}, _timeout) when error != nil, do: {:error, error}
  def read(%__MODULE__{done?: true} = transport, _timeout), do: {:done, transport}

  def read(%__MODULE__{} = transport, timeout) do
    with {:ok, transport} <- receive_responses(transport, timeout), do: read(transport, timeout)
  end

  @doc "Writes to the raw stream after an upgrade."
  @spec write(t, iodata) :: :ok | {:error, TransportError.t()}
  def write(%__MODULE__{status: 101} = transport, data) do
    transport.conn
    |> HTTP1.get_socket()
    |> transport.socket_module.send(data)
    |> normalize_socket_result(transport)
  end

  @doc "Closes the sending half of the raw stream, which the process in the container sees as the end of its input."
  @spec close_write(t) :: :ok | {:error, TransportError.t()}
  def close_write(%__MODULE__{status: 101} = transport) do
    transport.conn
    |> HTTP1.get_socket()
    |> transport.socket_module.shutdown(:write)
    |> normalize_socket_result(transport)
  end

  @spec close(t) :: :ok
  def close(%__MODULE__{conn: conn}) do
    {:ok, _conn} = HTTP1.close(conn)
    :ok
  end

  @doc "Builds an error for a response that breaks the protocol."
  @spec protocol_error(t, term, String.t()) :: TransportError.t()
  def protocol_error(%__MODULE__{endpoint: endpoint}, reason, detail),
    do: TransportError.new(endpoint, reason, detail)

  defp connect(%Client{endpoint: endpoint} = client) do
    transport = %__MODULE__{
      endpoint: Client.format_endpoint(endpoint),
      socket_module: socket_module(endpoint)
    }

    case connect_endpoint(endpoint, client) do
      {:ok, conn} -> {:ok, %{transport | conn: conn}}
      {:error, error} -> {:error, wrap_error(transport, error)}
    end
  end

  defp connect_endpoint({:unix, path}, client) do
    HTTP1.connect(:http, {:local, path}, 0, connect_options(client, [], hostname: "localhost"))
  end

  defp connect_endpoint({:tcp, host, port}, client) do
    HTTP1.connect(:http, host, port, connect_options(client, inet6: true))
  end

  defp connect_endpoint({:tls, host, port}, client) do
    HTTP1.connect(:https, host, port, connect_options(client, [inet6: true] ++ client.tls))
  end

  defp connect_options(client, transport_opts, opts \\ []) do
    transport_opts =
      [timeout: client.connect_timeout, send_timeout: client.receive_timeout] ++ transport_opts

    [mode: :passive, transport_opts: transport_opts] ++ opts
  end

  defp exchange(transport, method, target, headers, body, timeout) do
    with {:ok, transport} <- send_request(transport, method, target, headers, body) do
      read_head(transport, timeout)
    end
  end

  # An upload runs code of the caller, which can raise or throw.
  defp close_on_failure(transport, fun) do
    case fun.() do
      {:ok, transport} ->
        {:ok, transport}

      {:error, error} ->
        close(transport)
        {:error, error}
    end
  catch
    kind, reason ->
      close(transport)
      :erlang.raise(kind, reason, __STACKTRACE__)
  end

  defp send_request(transport, method, target, headers, {:upload, data}) do
    headers = [{"expect", "100-continue"} | headers] ++ content_length(data)

    with {:ok, transport} <- start_request(transport, method, target, headers, :stream),
         {:ok, transport} <- await_continue(transport) do
      send_upload(transport, upload_chunks(data))
    end
  end

  defp send_request(transport, method, target, headers, body) do
    start_request(transport, method, target, headers, body)
  end

  defp start_request(transport, method, target, headers, body) do
    case HTTP1.request(transport.conn, method, target, headers, body) do
      {:ok, conn, ref} -> {:ok, %{transport | conn: conn, ref: ref}}
      {:error, _conn, error} -> {:error, wrap_error(transport, error)}
    end
  end

  # A daemon that rejects an upload answers and closes the connection without reading the body. The next write then
  # fails, and the answer is lost with the socket. Asking first is what makes "no such container" reach the caller.
  defp await_continue(transport) do
    case receive_responses(transport, @continue_timeout) do
      {:ok, %{continue?: false, status: nil} = transport} -> await_continue(transport)
      {:ok, transport} -> {:ok, transport}
      # The header is only a hint. Send the body anyway if nobody reacts to it.
      {:error, %TransportError{reason: :timeout}} -> {:ok, transport}
      {:error, error} -> {:error, error}
    end
  end

  defp send_upload(%{status: status} = transport, _chunks) when status != nil,
    do: {:ok, transport}

  defp send_upload(transport, chunks) do
    chunks
    |> Stream.concat([:eof])
    |> Enum.reduce_while({:ok, transport}, fn chunk, {:ok, transport} ->
      case send_chunk(transport, chunk) do
        {:ok, %{status: nil} = transport} -> {:cont, {:ok, transport}}
        # The daemon has answered before the end of the body, so it does not want the rest.
        {:ok, transport} -> {:halt, {:ok, transport}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp send_chunk(transport, chunk) do
    case HTTP1.stream_request_body(transport.conn, transport.ref, chunk) do
      {:ok, conn} -> poll_responses(%{transport | conn: conn})
      {:error, _conn, error} -> {:error, wrap_error(transport, error)}
    end
  end

  defp poll_responses(transport) do
    case receive_responses(transport, 0) do
      {:error, %TransportError{reason: :timeout}} -> {:ok, transport}
      result -> result
    end
  end

  defp content_length(data) when is_binary(data) or is_list(data) do
    [{"content-length", data |> IO.iodata_length() |> Integer.to_string()}]
  end

  defp content_length(_enumerable), do: []

  defp upload_chunks(data) when is_binary(data) or is_list(data) do
    data |> IO.iodata_to_binary() |> Stream.unfold(&next_upload_chunk/1)
  end

  defp upload_chunks(enumerable), do: enumerable

  defp next_upload_chunk(""), do: nil

  defp next_upload_chunk(<<chunk::binary-size(@upload_chunk_size), rest::binary>>),
    do: {chunk, rest}

  defp next_upload_chunk(last_chunk), do: {last_chunk, ""}

  # The status can arrive before the headers.
  defp read_head(%{head?: true} = transport, _timeout), do: {:ok, transport}
  defp read_head(%{error: error}, _timeout) when error != nil, do: {:error, error}

  defp read_head(transport, timeout) do
    with {:ok, transport} <- receive_responses(transport, timeout),
         do: read_head(transport, timeout)
  end

  defp receive_responses(transport, timeout) do
    case HTTP1.recv(transport.conn, 0, timeout) do
      {:ok, conn, responses} ->
        {:ok, Enum.reduce(responses, %{transport | conn: conn}, &put_response/2)}

      {:error, _conn, error, []} ->
        {:error, wrap_error(transport, error)}

      # Hand out what arrived before the failure first.
      {:error, conn, error, responses} ->
        transport = Enum.reduce(responses, %{transport | conn: conn}, &put_response/2)
        {:ok, %{transport | error: wrap_error(transport, error)}}
    end
  end

  # Informational responses such as "100 Continue" come before the real one, and leave the status unset.
  defp put_response({:status, _ref, status}, transport)
       when status in 100..199 and status != 101 do
    %{transport | continue?: true}
  end

  defp put_response({:status, _ref, status}, transport), do: %{transport | status: status}
  defp put_response({:headers, _ref, _headers}, %{status: nil} = transport), do: transport

  # Trailers come after the body and are headers too.
  defp put_response({:headers, _ref, headers}, transport) do
    %{transport | head?: true, headers: transport.headers ++ headers}
  end

  defp put_response({:data, _ref, data}, transport),
    do: %{transport | buffer: transport.buffer <> data}

  defp put_response({:done, _ref}, transport), do: %{transport | done?: true}

  defp put_response({:error, _ref, error}, transport),
    do: %{transport | error: wrap_error(transport, error)}

  defp socket_module({:tls, _host, _port}), do: :ssl
  defp socket_module(_endpoint), do: :gen_tcp

  defp normalize_socket_result(:ok, _transport), do: :ok

  defp normalize_socket_result({:error, reason}, transport) do
    {:error, wrap_error(transport, %Mint.TransportError{reason: reason})}
  end

  defp wrap_error(%{endpoint: endpoint}, %{reason: reason} = error) do
    TransportError.new(endpoint, reason, error |> Exception.message() |> String.trim())
  end
end
