defmodule DockerElixir.Request do
  @moduledoc false

  # Builds a request step by step, then runs it in the way that fits the response.

  alias DockerElixir.APIError
  alias DockerElixir.Client
  alias DockerElixir.Stream.Chunks
  alias DockerElixir.Stream.Decoder
  alias DockerElixir.Stream.Frames
  alias DockerElixir.Stream.JSONLines
  alias DockerElixir.Stream.RawFrames
  alias DockerElixir.Stream.Reader
  alias DockerElixir.Transport
  alias DockerElixir.VersionError

  # Headers can hold registry credentials, and a body can hold secrets.
  @derive {Inspect, except: [:body, :headers]}
  @enforce_keys [:client, :method, :receive_timeout, :target]
  defstruct [:body, :client, :error, :method, :receive_timeout, :target, headers: [], query: []]

  @typedoc "A path segment. A `:reference`, such as an image name, may contain slashes and colons."
  @type segment :: String.t() | {:reference, String.t()}

  @typedoc "What a response body holds."
  @type format :: :chunks | :frames | :json_lines

  @type method :: :delete | :get | :head | :post | :put

  @type t :: %__MODULE__{
          body: Transport.body(),
          client: Client.t(),
          error: VersionError.t() | nil,
          headers: [{String.t(), String.t()}],
          method: method,
          query: [{String.t(), String.t()}],
          receive_timeout: timeout,
          target: String.t()
        }

  @type error :: DockerElixir.error()

  @spec new(Client.t(), method, [segment]) :: t
  def new(%Client{} = client, method, segments) do
    %__MODULE__{
      client: client,
      method: method,
      receive_timeout: client.receive_timeout,
      target:
        version_prefix(client.api_version) <>
          "/" <> Enum.map_join(segments, "/", &encode_segment/1)
    }
  end

  @doc "Adds query parameters. Skips `nil`, and repeats the parameter for each value of a list."
  @spec put_query(t, Enumerable.t({atom | String.t(), term})) :: t
  def put_query(%__MODULE__{} = request, params) do
    params =
      for {name, value} <- params,
          value != nil,
          item <- List.wrap(value),
          do: {to_string(name), to_string(item)}

    %{request | query: request.query ++ params}
  end

  @doc "Adds query parameters whose values are JSON documents. Skips `nil`."
  @spec put_json_query(t, Enumerable.t({atom | String.t(), term})) :: t
  def put_json_query(%__MODULE__{} = request, params) do
    put_query(
      request,
      for({name, value} <- params, value != nil, do: {name, JSON.encode!(value)})
    )
  end

  @spec put_header(t, String.t(), String.t() | nil) :: t
  def put_header(%__MODULE__{} = request, _name, nil), do: request

  def put_header(%__MODULE__{} = request, name, value),
    do: %{request | headers: [{name, value} | request.headers]}

  @doc "Adds registry credentials, encoded the way the daemon expects them."
  @spec put_auth(t, map | nil, String.t()) :: t
  def put_auth(request, auth, header \\ "x-registry-auth")
  def put_auth(%__MODULE__{} = request, nil, _header), do: request

  def put_auth(%__MODULE__{} = request, auth, header) do
    put_header(request, header, auth |> JSON.encode!() |> Base.url_encode64())
  end

  @spec put_json(t, term) :: t
  def put_json(%__MODULE__{} = request, body) do
    put_header(
      %{request | body: JSON.encode_to_iodata!(body)},
      "content-type",
      "application/json"
    )
  end

  @doc "Sets a body that can be too large for memory."
  @spec put_upload(t, iodata | Enumerable.t(), String.t()) :: t
  def put_upload(%__MODULE__{} = request, data, content_type \\ "application/x-tar") do
    put_header(%{request | body: {:upload, data}}, "content-type", content_type)
  end

  @spec put_receive_timeout(t, timeout) :: t
  def put_receive_timeout(%__MODULE__{} = request, timeout),
    do: %{request | receive_timeout: timeout}

  @doc "Waits longer for calls that make the daemon wait. A negative number of seconds means forever."
  @spec extend_receive_timeout(t, integer | nil) :: t
  def extend_receive_timeout(%__MODULE__{receive_timeout: timeout} = request, seconds)
      when seconds == nil or timeout == :infinity,
      do: request

  def extend_receive_timeout(%__MODULE__{} = request, seconds) when seconds < 0 do
    put_receive_timeout(request, :infinity)
  end

  def extend_receive_timeout(%__MODULE__{receive_timeout: timeout} = request, seconds) do
    put_receive_timeout(request, timeout + seconds * 1_000)
  end

  @doc """
  Fails the request if `value` is set and the API version is too old for it.

  An older daemon ignores parameters it does not know, which can do something else than what was asked.
  """
  @spec require_version(t, term, Client.version(), String.t()) :: t
  def require_version(request, value, required, feature)

  def require_version(
        %__MODULE__{error: nil, client: %{api_version: version}} = request,
        value,
        required,
        feature
      )
      when value not in [nil, false, []] and version < required do
    version = Client.format_version(version)
    required = Client.format_version(required)
    message = "#{feature} needs Docker API #{required}, but this client uses #{version}"

    %{request | error: %VersionError{message: message, required: required, version: version}}
  end

  def require_version(%__MODULE__{} = request, _value, _required, _feature), do: request

  @doc "Runs a request whose response body does not matter."
  @spec run(t) :: :ok | {:error, error}
  def run(%__MODULE__{} = request) do
    with {:ok, transport} <- open(request), do: Transport.close(transport)
  end

  @doc "Runs a request and decodes the JSON body. An empty body gives `nil`."
  @spec run_json(t) :: {:ok, term} | {:error, error}
  def run_json(%__MODULE__{} = request) do
    with {:ok, transport} <- open(request) do
      result = read_body(transport, request.receive_timeout, [])
      Transport.close(transport)
      with {:ok, body} <- result, do: decode_json(transport, body)
    end
  end

  @doc "Runs a request for a JSON list. The daemon sends `null` for some empty lists."
  @spec run_list(t) :: {:ok, [term]} | {:error, error}
  def run_list(%__MODULE__{} = request) do
    with {:ok, body} <- run_json(request), do: {:ok, body || []}
  end

  @doc "Runs a request and returns the headers of the response, with lowercase names."
  @spec run_headers(t) :: {:ok, %{String.t() => String.t()}} | {:error, error}
  def run_headers(%__MODULE__{} = request) do
    with {:ok, transport} <- open(request) do
      Transport.close(transport)
      {:ok, Map.new(transport.headers)}
    end
  end

  @doc "Runs a request and collects every item of the response."
  @spec collect(t, format) :: {:ok, list} | {:error, error}
  def collect(%__MODULE__{} = request, format) do
    with {:ok, reader} <- open_reader(request, format), do: Reader.collect(reader)
  end

  @doc "Runs a request and returns the whole body as a binary."
  @spec collect_binary(t) :: {:ok, binary} | {:error, error}
  def collect_binary(%__MODULE__{} = request) do
    with {:ok, chunks} <- collect(request, :chunks), do: {:ok, IO.iodata_to_binary(chunks)}
  end

  @doc "Returns a lazy stream of items. The request runs when the stream is enumerated, once for each enumeration."
  @spec stream!(t, format) :: Enumerable.t()
  def stream!(%__MODULE__{} = request, format) do
    Reader.stream!(fn ->
      case open_reader(request, format) do
        {:ok, reader} -> reader
        {:error, error} -> raise error
      end
    end)
  end

  @doc "Asks the daemon to turn the connection into a raw, two-way stream."
  @spec hijack(t) :: {:ok, Reader.t()} | {:error, error}
  def hijack(%__MODULE__{} = request) do
    request = request |> put_header("connection", "Upgrade") |> put_header("upgrade", "tcp")

    with {:ok, transport} <- open(request) do
      if transport.status == 101 do
        # An idle terminal is not a broken one.
        new_reader(transport, :frames, :infinity)
      else
        fail(
          transport,
          :not_upgraded,
          "expected status 101, got #{transport.status}. A proxy may have dropped the upgrade"
        )
      end
    end
  end

  # A 304 means that the container is already started or stopped, which is what the caller wanted.
  defp open(%{error: nil} = request) do
    method = request.method |> Atom.to_string() |> String.upcase()

    with {:ok, transport} <-
           Transport.open(
             request.client,
             method,
             target(request),
             request.headers,
             request.body,
             request.receive_timeout
           ) do
      if transport.status in 200..299 or transport.status in [101, 304] do
        {:ok, transport}
      else
        {:error, read_api_error(transport, request.receive_timeout)}
      end
    end
  end

  defp open(%{error: error}), do: {:error, error}

  defp open_reader(request, format) do
    with {:ok, transport} <- open(request),
         do: new_reader(transport, format, request.receive_timeout)
  end

  defp new_reader(transport, format, timeout) do
    case decoder_module(format, transport.headers) do
      {:ok, module} ->
        {:ok, %Reader{decoder: Decoder.new(module), timeout: timeout, transport: transport}}

      {:error, content_type} ->
        fail(
          transport,
          {:unexpected_content_type, content_type},
          "unexpected content type #{inspect(content_type)}"
        )
    end
  end

  defp decoder_module(:chunks, _headers), do: {:ok, Chunks}
  defp decoder_module(:json_lines, _headers), do: {:ok, JSONLines}

  defp decoder_module(:frames, headers) do
    case List.keyfind(headers, "content-type", 0) do
      {_name, "application/vnd.docker.multiplexed-stream" <> _params} -> {:ok, Frames}
      {_name, "application/vnd.docker.raw-stream" <> _params} -> {:ok, RawFrames}
      {_name, content_type} -> {:error, content_type}
      nil -> {:error, nil}
    end
  end

  defp fail(transport, reason, detail) do
    Transport.close(transport)
    {:error, Transport.protocol_error(transport, reason, detail)}
  end

  defp read_api_error(transport, timeout) do
    body =
      case read_body(transport, timeout, []) do
        {:ok, body} -> body
        # The status already says what went wrong.
        {:error, _error} -> ""
      end

    Transport.close(transport)
    APIError.from_response(transport.status, body)
  end

  defp read_body(transport, timeout, chunks) do
    case Transport.read(transport, timeout) do
      {:ok, chunk, transport} -> read_body(transport, timeout, [chunks, chunk])
      {:done, _transport} -> {:ok, IO.iodata_to_binary(chunks)}
      {:error, error} -> {:error, error}
    end
  end

  defp decode_json(_transport, ""), do: {:ok, nil}

  defp decode_json(transport, body) do
    case JSON.decode(body) do
      {:ok, term} ->
        {:ok, term}

      {:error, _reason} ->
        {:error,
         Transport.protocol_error(transport, :invalid_json, "the response is not valid JSON")}
    end
  end

  defp version_prefix(nil), do: ""
  defp version_prefix(version), do: "/v" <> Client.format_version(version)

  defp target(%{query: [], target: target}), do: target
  defp target(%{query: query, target: target}), do: target <> "?" <> URI.encode_query(query)

  defp encode_segment({:reference, reference}) do
    reference |> String.split("/") |> Enum.each(&check_segment!(&1, reference))
    URI.encode(reference, &(URI.char_unreserved?(&1) or &1 in [?/, ?:]))
  end

  defp encode_segment(segment) do
    check_segment!(segment, segment)
    URI.encode(segment, &URI.char_unreserved?/1)
  end

  # The daemon normalizes paths, so these would reach another operation. An empty ID turns "inspect" into "list".
  defp check_segment!(segment, name) when segment in ["", ".", ".."] do
    raise ArgumentError, "expected an ID or a name, got: #{inspect(name)}"
  end

  defp check_segment!(_segment, _name), do: :ok
end
