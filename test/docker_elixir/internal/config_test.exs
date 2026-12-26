defmodule DockerElixir.ConfigTest do
  use ExUnit.Case, async: true

  alias DockerElixir.Config
  alias DockerElixir.ConfigError

  @moduletag :tmp_dir

  @default {{:unix, "/var/run/docker.sock"}, []}

  describe "locate/2 order" do
    test "falls back to the standard socket", %{tmp_dir: dir} do
      assert Config.locate([], %{}) == {:ok, @default}
      assert Config.locate([], %{"HOME" => dir}) == {:ok, @default}

      assert Config.locate([], %{
               "DOCKER_CONFIG" => dir,
               "DOCKER_HOST" => "",
               "DOCKER_CONTEXT" => ""
             }) == {:ok, @default}
    end

    test "uses the first setting that is present", %{tmp_dir: dir} do
      for name <- ["one", "two", "three"], do: write_context(dir, name, "unix:///#{name}.sock")
      write_config(dir, ~s({"currentContext":"one"}))
      env = %{"DOCKER_CONFIG" => dir}

      assert Config.locate([], env) == {:ok, {{:unix, "/one.sock"}, []}}

      env = Map.put(env, "DOCKER_CONTEXT", "two")
      assert Config.locate([], env) == {:ok, {{:unix, "/two.sock"}, []}}

      env = Map.put(env, "DOCKER_HOST", "unix:///env.sock")
      assert Config.locate([], env) == {:ok, {{:unix, "/env.sock"}, []}}
      assert Config.locate([context: "three"], env) == {:ok, {{:unix, "/three.sock"}, []}}
      assert Config.locate([host: "unix:///opt.sock"], env) == {:ok, {{:unix, "/opt.sock"}, []}}
    end

    test "treats the default context as DOCKER_HOST or the standard socket", %{tmp_dir: dir} do
      write_config(dir, ~s({"currentContext":"default"}))

      assert Config.locate([], %{"DOCKER_CONFIG" => dir}) == {:ok, @default}
      assert Config.locate([context: "default"], %{}) == {:ok, @default}

      assert Config.locate([context: "default"], %{"DOCKER_HOST" => "unix:///env.sock"}) ==
               {:ok, {{:unix, "/env.sock"}, []}}
    end

    test "looks for the configuration in the home directory", %{tmp_dir: dir} do
      write_context(Path.join(dir, ".docker"), "home", "unix:///home.sock")
      write_config(Path.join(dir, ".docker"), ~s({"currentContext":"home"}))

      assert Config.locate([], %{"HOME" => dir}) == {:ok, {{:unix, "/home.sock"}, []}}
    end
  end

  describe "locate/2 hosts" do
    test "parses addresses and fills in the ports of Docker" do
      assert locate_host("tcp://10.0.0.5") == {:ok, {{:tcp, "10.0.0.5", 2375}, []}}
      assert locate_host("tcp://10.0.0.5:1234/") == {:ok, {{:tcp, "10.0.0.5", 1234}, []}}
      assert locate_host("http://docker.local") == {:ok, {{:tcp, "docker.local", 2375}, []}}
      assert locate_host("http://docker.local:80") == {:ok, {{:tcp, "docker.local", 80}, []}}
      assert locate_host("tcp://[::1]:2375") == {:ok, {{:tcp, "::1", 2375}, []}}

      assert locate_host("https://docker.local") ==
               {:ok, {{:tls, "docker.local", 2376}, [verify: :verify_peer]}}
    end

    test "rejects what it cannot use" do
      for {host, message} <- [
            {"ssh://user@host", "ssh:// hosts are not supported yet"},
            {"npipe:////./pipe/docker_engine", "unsupported Docker host"},
            {"localhost:2375", "unsupported Docker host"},
            {"tcp://", "has no address"},
            {"tcp://host/prefix", "cannot have a path"},
            {"unix://", "no path to a socket"}
          ] do
        assert {:error, %ConfigError{} = error} = locate_host(host)
        assert error.message =~ message
      end
    end
  end

  describe "locate/2 TLS" do
    test "reads certificates from DOCKER_CERT_PATH and always verifies", %{tmp_dir: dir} do
      write_certs(dir)
      expected = {:ok, {{:tls, "h", 2376}, [verify: :verify_peer] ++ cert_options(dir)}}

      assert locate_host("tcp://h", %{"DOCKER_CERT_PATH" => dir, "DOCKER_TLS_VERIFY" => "1"}) ==
               expected

      assert locate_host("tcp://h", %{"DOCKER_CERT_PATH" => dir}) == expected

      assert locate_host("tcp://h", %{"DOCKER_CONFIG" => dir, "DOCKER_TLS_VERIFY" => "1"}) ==
               expected

      assert locate_host("tcp://h", %{"DOCKER_CONFIG" => dir}) == {:ok, {{:tcp, "h", 2375}, []}}
    end

    test "prefers the option, and only skips verification when told to", %{tmp_dir: dir} do
      env = %{"DOCKER_CERT_PATH" => dir, "DOCKER_TLS_VERIFY" => "1"}

      assert Config.locate([host: "tcp://h", tls: []], env) ==
               {:ok, {{:tls, "h", 2376}, [verify: :verify_peer]}}

      assert Config.locate([host: "tcp://h:99", tls: [verify: false]], env) ==
               {:ok, {{:tls, "h", 99}, [verify: :verify_none]}}
    end

    test "ignores the environment for sockets, but not the option" do
      assert locate_host("unix:///d.sock", %{
               "DOCKER_TLS_VERIFY" => "1",
               "DOCKER_CERT_PATH" => "/"
             }) ==
               {:ok, {{:unix, "/d.sock"}, []}}

      assert {:error, %ConfigError{message: "the :tls option cannot be used" <> _}} =
               Config.locate([host: "unix:///d.sock", tls: []], %{})
    end

    test "reports missing files", %{tmp_dir: dir} do
      write_certs(dir)
      File.rm!(Path.join(dir, "key.pem"))

      assert {:error, %ConfigError{message: "a TLS client certificate needs both" <> _}} =
               locate_host("tcp://h", %{"DOCKER_CERT_PATH" => dir})

      assert {:error, %ConfigError{message: "TLS certificate directory /nope does not exist"}} =
               locate_host("tcp://h", %{"DOCKER_CERT_PATH" => "/nope"})

      assert {:error, %ConfigError{message: "TLS file /nope.pem does not exist"}} =
               Config.locate([host: "tcp://h", tls: [cacertfile: "/nope.pem"]], %{})
    end
  end

  describe "locate/2 contexts" do
    test "uses the certificates of the context", %{tmp_dir: dir} do
      certs = write_context(dir, "remote", "tcp://h:2376")
      write_certs(certs)

      assert Config.locate([context: "remote"], %{
               "DOCKER_CONFIG" => dir,
               "DOCKER_CERT_PATH" => "/ignored"
             }) ==
               {:ok, {{:tls, "h", 2376}, [verify: :verify_peer] ++ cert_options(certs)}}
    end

    test "follows SkipTLSVerify, which the user set on the context", %{tmp_dir: dir} do
      write_context(dir, "insecure", "tcp://h:2376", %{"SkipTLSVerify" => true})

      assert Config.locate([context: "insecure"], %{"DOCKER_CONFIG" => dir}) ==
               {:ok, {{:tls, "h", 2376}, [verify: :verify_none]}}
    end

    test "reports contexts and files that cannot be used", %{tmp_dir: dir} do
      env = %{"DOCKER_CONFIG" => dir}

      assert {:error, %ConfigError{message: "context \"nope\" does not exist" <> _}} =
               Config.locate([context: "nope"], env)

      assert {:error, %ConfigError{message: "cannot look up context" <> _}} =
               Config.locate([context: "nope"], %{})

      write_context(dir, "empty", nil)
      assert {:error, %ConfigError{message: message}} = Config.locate([context: "empty"], env)
      assert message == "context \"empty\" has no Docker endpoint"

      write_config(dir, "{oops")
      assert {:error, %ConfigError{message: message}} = Config.locate([], env)
      assert message =~ "config.json is not a valid JSON object"
    end
  end

  defp locate_host(host, env \\ %{}), do: Config.locate([], Map.put(env, "DOCKER_HOST", host))

  defp write_config(dir, contents), do: File.write!(Path.join(dir, "config.json"), contents)

  defp write_context(dir, name, host, extra \\ %{}) do
    digest = :sha256 |> :crypto.hash(name) |> Base.encode16(case: :lower)
    meta_dir = Path.join([dir, "contexts", "meta", digest])
    endpoint = Map.merge(%{"Host" => host, "SkipTLSVerify" => false}, extra)

    File.mkdir_p!(meta_dir)

    File.write!(
      Path.join(meta_dir, "meta.json"),
      JSON.encode!(%{"Name" => name, "Endpoints" => %{"docker" => endpoint}})
    )

    Path.join([dir, "contexts", "tls", digest, "docker"])
  end

  defp write_certs(dir) do
    File.mkdir_p!(dir)
    for {_option, path} <- cert_options(dir), do: File.write!(path, "")
  end

  defp cert_options(dir) do
    [
      cacertfile: Path.join(dir, "ca.pem"),
      certfile: Path.join(dir, "cert.pem"),
      keyfile: Path.join(dir, "key.pem")
    ]
  end
end
