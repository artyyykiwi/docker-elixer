defmodule DockerElixir.TransportTest do
  use ExUnit.Case, async: true

  import DockerElixir.FakeDaemon

  alias DockerElixir.Client
  alias DockerElixir.Transport
  alias DockerElixir.TransportError

  @upgraded "HTTP/1.1 101 UPGRADED\r\nContent-Type: application/vnd.docker.raw-stream\r\nConnection: Upgrade\r\nUpgrade: tcp\r\n\r\n"

  describe "open/6" do
    test "returns the status and headers, and the body on demand" do
      client = serve({:stream, 200, [{"X-Test", "1"}], ["one", "two"]})

      assert {:ok, transport} = open(client)
      assert transport.status == 200
      assert {"x-test", "1"} in transport.headers
      assert read_all(transport) == "onetwo"
    end

    test "accepts a response that is split at any byte" do
      responses = [
        {"HTTP/1.1 200 OK\r\nX-A: 1\r\nTransfer-Encoding: chunked\r\n\r\n2\r\nhi\r\n0\r\n\r\n",
         200, "hi"},
        {"HTTP/1.1 101 UPGRADED\r\nX-A: 1\r\nUpgrade: tcp\r\n\r\nhi", 101, "hi"},
        {"HTTP/1.1 404 Nope\r\nX-A: 1\r\nContent-Length: 2\r\n\r\nno", 404, "no"}
      ]

      for {response, status, body} <- responses, position <- 1..(byte_size(response) - 1) do
        client = serve(fn socket, _request -> send_split(socket, response, position) end)

        assert {:ok, %{status: ^status} = transport} = open(client)
        assert {"x-a", "1"} in transport.headers
        assert read_all(transport) == body
      end
    end

    test "names the daemon when it cannot be reached" do
      client = %Client{endpoint: {:unix, "/nope.sock"}}

      assert {:error, %TransportError{reason: :enoent, endpoint: "unix:///nope.sock"} = error} =
               open(client)

      assert Exception.message(error) =~
               "request to the Docker daemon at unix:///nope.sock failed: no such file"
    end

    test "gives up when the daemon does not answer" do
      client = serve(fn socket, _request -> :gen_tcp.recv(socket, 0) end)

      assert {:error, %TransportError{reason: :timeout}} = open(client, timeout: 20)
      assert assert_closed()
    end

    test "reports a connection that closes before the response" do
      client = serve(fn socket, _request -> :gen_tcp.shutdown(socket, :read_write) end)
      assert {:error, %TransportError{reason: :closed}} = open(client)
    end

    test "connects over TCP" do
      {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
      {:ok, port} = :inet.port(listener)

      task =
        Task.async(fn ->
          {:ok, socket} = :gen_tcp.accept(listener)
          {:ok, request} = :gen_tcp.recv(socket, 0)
          :ok = :gen_tcp.send(socket, "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nOK")
          request
        end)

      assert {:ok, transport} = open(%Client{endpoint: {:tcp, "localhost", port}})
      assert read_all(transport) == "OK"
      assert Task.await(task) =~ "host: localhost:#{port}\r\n"
    end
  end

  describe "uploads" do
    test "sends iodata with its length and an enumerable in chunks" do
      client = serve([{200, ""}, {200, ""}])
      large = :binary.copy("0123456789", 20_000)

      assert {:ok, transport} = open(client, body: {:upload, [large, "end"]})
      Transport.close(transport)

      assert assert_request("PUT", "/", body: large <> "end").headers["content-length"] ==
               "200003"

      assert {:ok, transport} = open(client, body: {:upload, Stream.map(1..3, &"part #{&1}\n")})
      Transport.close(transport)
      request = assert_request("PUT", "/", body: "part 1\npart 2\npart 3\n")
      assert request.headers["transfer-encoding"] == "chunked"
    end

    test "returns the answer of a daemon that does not want the body" do
      client = serve({:reject, 404, %{"message" => "no such container"}})
      test = self()
      body = Stream.repeatedly(fn -> send(test, {:body_read, "data"}) |> elem(1) end)

      assert {:ok, transport} = open(client, body: {:upload, body})
      assert transport.status == 404
      assert read_all(transport) =~ "no such container"
      refute_received {:body_read, _data}
    end

    test "stops when the daemon answers in the middle of the body" do
      client =
        serve(
          {:unread,
           fn socket, _request ->
             :ok = :gen_tcp.send(socket, "HTTP/1.1 100 Continue\r\n\r\n")
             {:ok, _chunk} = :gen_tcp.recv(socket, 0)
             :gen_tcp.send(socket, "HTTP/1.1 500 Error\r\nContent-Length: 4\r\n\r\nfull")
           end}
        )

      # Endless, but slow enough not to fill the buffer of the socket before the answer arrives.
      body = 1 |> Stream.interval() |> Stream.map(&Integer.to_string/1)
      assert {:ok, %{status: 500} = transport} = open(client, body: {:upload, body})
      assert read_all(transport) == "full"
    end

    test "closes the connection when the body raises" do
      client =
        serve(
          {:unread,
           fn socket, _request -> :gen_tcp.send(socket, "HTTP/1.1 100 Continue\r\n\r\n") end}
        )

      body = Stream.map([1], fn _ -> raise "broken body" end)

      assert_raise RuntimeError, "broken body", fn -> open(client, body: {:upload, body}) end
      assert assert_closed()
    end
  end

  describe "upgraded connections" do
    test "keep output that arrives in the same packet as the headers" do
      client = serve(fn socket, _request -> :gen_tcp.send(socket, @upgraded <> "early") end)

      assert {:ok, %{status: 101} = transport} = open(client)
      assert {:ok, "early", transport} = Transport.read(transport, 1_000)
      Transport.close(transport)
      assert assert_closed()
    end

    test "carry data both ways and can be half closed" do
      client = serve(&echo_until_eof/2)

      assert {:ok, transport} = open(client)
      assert Transport.write(transport, ["pi", "ng"]) == :ok
      assert {:ok, "ping", transport} = Transport.read(transport, 1_000)
      assert {:error, %TransportError{reason: :timeout}} = Transport.read(transport, 10)
      assert Transport.close_write(transport) == :ok
      assert {:ok, "bye", transport} = Transport.read(transport, 1_000)
      assert {:done, transport} = Transport.read(transport, 1_000)
      assert Transport.close(transport) == :ok
    end
  end

  describe "TLS" do
    @describetag :capture_log
    @describetag :tmp_dir

    test "authenticates both sides, and verifies the daemon", %{tmp_dir: dir} do
      %{server_config: server, client_config: client} = certificates()

      {port, server_task} =
        serve_tls(server ++ [verify: :verify_peer, fail_if_no_peer_cert: true], 1)

      tls = write_pem_files(dir, client)

      assert {:ok, transport} = open(tls_client(port, [verify: :verify_peer] ++ tls))
      assert read_all(transport) == "secure"
      assert Task.await(server_task) == [:ok]
    end

    test "refuses a daemon that it cannot verify, unless told not to" do
      %{server_config: server} = certificates()
      {port, _task} = serve_tls(server, 2)

      assert {:error, %TransportError{reason: {:tls_alert, _alert}}} =
               open(tls_client(port, verify: :verify_peer))

      assert {:ok, transport} = open(tls_client(port, verify: :verify_none))
      assert read_all(transport) == "secure"
    end
  end

  defp open(client, opts \\ []) do
    body = opts[:body]
    method = if body, do: "PUT", else: "GET"
    Transport.open(client, method, "/", [], body, Keyword.get(opts, :timeout, 2_000))
  end

  defp read_all(transport, body \\ "") do
    case Transport.read(transport, 2_000) do
      {:ok, data, transport} ->
        read_all(transport, body <> data)

      {:done, transport} ->
        Transport.close(transport)
        body
    end
  end

  defp send_split(socket, response, position) do
    {first, second} = :erlang.split_binary(response, position)
    :ok = :gen_tcp.send(socket, first)
    # Long enough for the client to read the first part on its own.
    Process.sleep(2)
    :ok = :gen_tcp.send(socket, second)
    :gen_tcp.shutdown(socket, :write)
  end

  defp echo_until_eof(socket, _request) do
    :ok = :gen_tcp.send(socket, @upgraded)
    echo(socket)
  end

  defp echo(socket) do
    case :gen_tcp.recv(socket, 0, 2_000) do
      {:ok, data} ->
        :ok = :gen_tcp.send(socket, data)
        echo(socket)

      {:error, :closed} ->
        :gen_tcp.send(socket, "bye")
        :gen_tcp.shutdown(socket, :write)
    end
  end

  defp tls_client(port, tls), do: %Client{endpoint: {:tls, "localhost", port}, tls: tls}

  defp serve_tls(config, connections) do
    {:ok, listener} = :ssl.listen(0, [:binary, active: false, log_level: :none] ++ config)
    {:ok, {_address, port}} = :ssl.sockname(listener)
    {port, Task.async(fn -> for _connection <- 1..connections, do: answer_tls(listener) end)}
  end

  defp answer_tls(listener) do
    {:ok, socket} = :ssl.transport_accept(listener)

    with {:ok, socket} <- :ssl.handshake(socket, 2_000),
         {:ok, _request} <- :ssl.recv(socket, 0, 2_000) do
      :ssl.send(socket, "HTTP/1.1 200 OK\r\nContent-Length: 6\r\n\r\nsecure")
    end
  end

  defp certificates do
    san = {:Extension, {2, 5, 29, 17}, false, [dNSName: ~c"localhost"]}
    key = {:namedCurve, :secp256r1}
    # The default digest is SHA-1, which current versions of OTP refuse.
    chain = %{
      root: [digest: :sha256, key: key],
      intermediates: [],
      peer: [digest: :sha256, key: key, extensions: [san]]
    }

    :public_key.pkix_test_data(%{server_chain: chain, client_chain: chain})
  end

  defp write_pem_files(dir, config) do
    {key_type, key} = config[:key]
    cas = for ca <- config[:cacerts], do: {:Certificate, ca, :not_encrypted}

    for {option, name, entries} <- [
          {:cacertfile, "ca.pem", cas},
          {:certfile, "cert.pem", [{:Certificate, config[:cert], :not_encrypted}]},
          {:keyfile, "key.pem", [{key_type, key, :not_encrypted}]}
        ] do
      path = Path.join(dir, name)
      File.write!(path, :public_key.pem_encode(entries))
      {option, path}
    end
  end
end
