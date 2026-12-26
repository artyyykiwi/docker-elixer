defmodule DockerElixir.FakeDaemon do
  @moduledoc false

  # An HTTP server on a temporary unix socket. It answers each connection with the next scripted response, and tells the
  # test process about every request and about every connection that the client closes.

  import ExUnit.Assertions
  import ExUnit.Callbacks

  alias DockerElixir.Client

  @timeout 5_000

  @typedoc """
  A scripted response.

    * `{status, body}` - a map or list is sent as JSON, a binary as it is
    * `{status, headers, body}` - the same with extra headers
    * `{:stream, status, headers, chunks}` - each chunk is sent on its own, then the response ends
    * `{:hang, status, headers, chunks}` - the same, but the response never ends
    * `{:reject, status, body}` - answers and closes without reading the request body
    * a function - gets the socket and the request, and does what it wants
    * `{:unread, function}` - the same, but the function also has to read the request body
  """
  @type response ::
          {pos_integer, term}
          | {pos_integer, [{String.t(), String.t()}], term}
          | {:stream | :hang, pos_integer, [{String.t(), String.t()}], [binary]}
          | {:reject, pos_integer, term}
          | (:gen_tcp.socket(), map -> term)
          | {:unread, (:gen_tcp.socket(), map -> term)}

  @doc "Starts a daemon and returns a client for it."
  @spec serve(response | [response], keyword) :: Client.t()
  def serve(responses, opts \\ []) do
    path =
      Path.join(
        System.tmp_dir!(),
        "docker_elixir_#{System.unique_integer([:positive])}_#{System.pid()}.sock"
      )

    {:ok, listener} =
      :gen_tcp.listen(0, [:binary, active: false, exit_on_close: false, ifaddr: {:local, path}])

    on_exit(fn -> File.rm(path) end)

    test = self()

    server = fn ->
      responses |> List.wrap() |> Enum.each(&answer_connection(listener, &1, test))
    end

    pid = start_supervised!({Task, server}, id: path)
    # Fails if there is nothing to serve and the task is already done, which is fine.
    _ = :gen_tcp.controlling_process(listener, pid)

    struct!(%Client{api_version: {1, 57}, endpoint: {:unix, path}, receive_timeout: 2_000}, opts)
  end

  @doc "Asserts the next request. Unless given, the query and the body have to be empty."
  @spec assert_request(String.t(), String.t(), keyword) :: map
  def assert_request(method, path, expected \\ []) do
    assert_receive {:fake_daemon, {:request, request}}, @timeout

    assert {request.method, request.path} == {method, path}
    assert Enum.sort(request.query) == expected |> Keyword.get(:query, []) |> Enum.sort()
    assert request.body == Keyword.get(expected, :body, "")

    for {name, value} <- Keyword.get(expected, :headers, []),
        do: assert({name, request.headers[name]} == {name, value})

    request
  end

  @doc "Asserts that the client closes the connection."
  @spec assert_closed :: true
  def assert_closed do
    assert_receive {:fake_daemon, :closed}, @timeout
    true
  end

  @doc "Encodes a frame of a multiplexed stream."
  @spec frame(0..255, binary) :: binary
  def frame(type, payload), do: <<type, 0, 0, 0, byte_size(payload)::32, payload::binary>>

  defp answer_connection(listener, response, test) do
    {:ok, socket} = :gen_tcp.accept(listener, @timeout)
    request = read_request(socket, response)
    send(test, {:fake_daemon, {:request, request}})
    answer(socket, request, response)

    # Nothing else is expected from the client, except in functions, which read what they need.
    if :gen_tcp.recv(socket, 0, @timeout) == {:error, :closed},
      do: send(test, {:fake_daemon, :closed})

    :gen_tcp.close(socket)
  end

  defp answer(socket, request, {:unread, function}), do: function.(socket, request)

  defp answer(socket, _request, {:reject, status, body}),
    do: answer(socket, nil, {status, [{"connection", "close"}], body})

  defp answer(socket, request, response) when is_function(response, 2),
    do: response.(socket, request)

  defp answer(socket, request, {status, body}), do: answer(socket, request, {status, [], body})

  defp answer(socket, _request, {kind, status, headers, chunks}) do
    :ok = :gen_tcp.send(socket, head(status, [{"transfer-encoding", "chunked"} | headers]))

    for chunk <- chunks do
      # The client may stop reading at any point.
      :gen_tcp.send(socket, [Integer.to_string(byte_size(chunk), 16), "\r\n", chunk, "\r\n"])
    end

    if kind == :stream, do: :gen_tcp.send(socket, "0\r\n\r\n")
  end

  defp answer(socket, _request, {status, headers, body}) when is_binary(body) do
    headers =
      if status in [204, 304],
        do: headers,
        else: [{"content-length", "#{byte_size(body)}"} | headers]

    :ok = :gen_tcp.send(socket, [head(status, headers), body])
  end

  defp answer(socket, request, {status, headers, body}) do
    answer(
      socket,
      request,
      {status, [{"content-type", "application/json"} | headers], JSON.encode!(body) <> "\n"}
    )
  end

  defp head(status, headers) do
    [
      "HTTP/1.1 #{status} Status\r\n",
      for({name, value} <- headers, do: "#{name}: #{value}\r\n"),
      "\r\n"
    ]
  end

  defp read_request(socket, response) do
    :ok = :inet.setopts(socket, packet: :http_bin)

    {:ok, {:http_request, method, {:abs_path, target}, _version}} =
      :gen_tcp.recv(socket, 0, @timeout)

    headers = read_headers(socket, %{})
    :ok = :inet.setopts(socket, packet: :raw)
    uri = URI.parse(target)

    %{
      body: read_body(socket, headers, response),
      headers: headers,
      method: to_string(method),
      path: uri.path,
      query: (uri.query || "") |> URI.query_decoder() |> Enum.to_list()
    }
  end

  defp read_headers(socket, headers) do
    case :gen_tcp.recv(socket, 0, @timeout) do
      {:ok, {:http_header, _, name, _, value}} ->
        read_headers(socket, Map.put(headers, name |> to_string() |> String.downcase(), value))

      {:ok, :http_eoh} ->
        headers
    end
  end

  defp read_body(_socket, _headers, {:reject, _status, _body}), do: ""
  defp read_body(_socket, _headers, {:unread, _function}), do: ""

  defp read_body(socket, %{"expect" => "100-continue"} = headers, response) do
    :ok = :gen_tcp.send(socket, "HTTP/1.1 100 Continue\r\n\r\n")
    read_body(socket, Map.delete(headers, "expect"), response)
  end

  defp read_body(socket, %{"transfer-encoding" => "chunked"}, _response),
    do: read_chunks(socket, "")

  defp read_body(_socket, %{"content-length" => "0"}, _response), do: ""

  defp read_body(socket, %{"content-length" => length} = headers, _response) do
    {:ok, body} = :gen_tcp.recv(socket, String.to_integer(length), @timeout)
    if headers["content-type"] == "application/json", do: JSON.decode!(body), else: body
  end

  defp read_body(_socket, _headers, _response), do: ""

  defp read_chunks(socket, body) do
    :ok = :inet.setopts(socket, packet: :line)
    {:ok, line} = :gen_tcp.recv(socket, 0, @timeout)
    :ok = :inet.setopts(socket, packet: :raw)

    case line |> String.trim() |> String.to_integer(16) do
      0 ->
        {:ok, "\r\n"} = :gen_tcp.recv(socket, 2, @timeout)
        body

      size ->
        {:ok, chunk} = :gen_tcp.recv(socket, size, @timeout)
        {:ok, "\r\n"} = :gen_tcp.recv(socket, 2, @timeout)
        read_chunks(socket, body <> chunk)
    end
  end
end
