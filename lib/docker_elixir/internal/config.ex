defmodule DockerElixir.Config do
  @moduledoc false

  # Finds the daemon the way the Docker CLI does. The environment is a parameter, so that tests can run concurrently.

  alias DockerElixir.Client
  alias DockerElixir.ConfigError

  @default_endpoint {:unix, "/var/run/docker.sock"}
  @tcp_port 2375
  @tls_port 2376

  @type env :: %{optional(String.t()) => String.t()}
  @type location :: {Client.endpoint(), tls :: keyword}

  @spec locate(keyword, env) :: {:ok, location} | {:error, ConfigError.t()}
  def locate(opts, env) do
    tls_given? = opts[:tls] != nil

    with {:ok, source} <- find_source(opts, env),
         {:ok, {endpoint, _tls} = location} <- resolve(source, opts[:tls], env) do
      # DOCKER_TLS_VERIFY may be set globally and means nothing for a socket, but the option was given on purpose.
      case endpoint do
        {:unix, path} when tls_given? ->
          error("the :tls option cannot be used with the unix socket #{path}")

        _endpoint ->
          {:ok, location}
      end
    end
  end

  defp find_source(opts, env) do
    cond do
      host = opts[:host] -> {:ok, {:host, host}}
      context = opts[:context] -> {:ok, context_source(context, env)}
      host = fetch_env(env, "DOCKER_HOST") -> {:ok, {:host, host}}
      context = fetch_env(env, "DOCKER_CONTEXT") -> {:ok, context_source(context, env)}
      true -> current_context_source(env)
    end
  end

  # "default" is not stored on disk. It stands for DOCKER_HOST or the standard socket.
  defp context_source("default", env) do
    case fetch_env(env, "DOCKER_HOST") do
      nil -> :default
      host -> {:host, host}
    end
  end

  defp context_source(name, _env), do: {:context, name}

  defp current_context_source(env) do
    with {:ok, config} <- read_cli_config(env) do
      case config["currentContext"] do
        name when is_binary(name) and name != "" -> {:ok, context_source(name, env)}
        _none -> {:ok, :default}
      end
    end
  end

  defp read_cli_config(env) do
    case config_dir(env) do
      nil -> {:ok, %{}}
      dir -> dir |> Path.join("config.json") |> read_optional_json()
    end
  end

  defp read_optional_json(path) do
    case File.read(path) do
      {:ok, contents} -> decode_object(contents, path)
      {:error, reason} when reason in [:enoent, :enotdir] -> {:ok, %{}}
      {:error, reason} -> file_error(path, reason)
    end
  end

  defp decode_object(contents, path) do
    case JSON.decode(contents) do
      {:ok, %{} = object} -> {:ok, object}
      _invalid -> error("#{path} is not a valid JSON object")
    end
  end

  defp resolve(:default, tls, _env), do: with_tls(@default_endpoint, tls)

  defp resolve({:host, host}, tls, env) do
    with {:ok, tls} <- tls_or_environment(tls, env), do: parse_host(host, tls)
  end

  defp resolve({:context, name}, tls, env) do
    with {:ok, dir} <- require_config_dir(name, env),
         {:ok, docker} <- read_context(dir, name),
         {:ok, tls} <- tls_or_context(tls, dir, name, docker) do
      parse_host(docker["Host"], tls)
    end
  end

  defp require_config_dir(name, env) do
    case config_dir(env) do
      nil ->
        error("cannot look up context #{inspect(name)}: neither DOCKER_CONFIG nor HOME is set")

      dir ->
        {:ok, dir}
    end
  end

  defp read_context(dir, name) do
    path = Path.join([dir, "contexts", "meta", context_digest(name), "meta.json"])

    with {:ok, contents} <- read_context_file(path, name),
         {:ok, meta} <- decode_object(contents, path) do
      case meta do
        %{"Endpoints" => %{"docker" => %{"Host" => host} = docker}} when is_binary(host) ->
          {:ok, docker}

        _no_endpoint ->
          error("context #{inspect(name)} has no Docker endpoint")
      end
    end
  end

  defp read_context_file(path, name) do
    case File.read(path) do
      {:ok, contents} -> {:ok, contents}
      {:error, :enoent} -> error("context #{inspect(name)} does not exist: #{path} not found")
      {:error, reason} -> file_error(path, reason)
    end
  end

  defp tls_or_environment(nil, env) do
    verify = fetch_env(env, "DOCKER_TLS_VERIFY")
    cert_path = fetch_env(env, "DOCKER_CERT_PATH")

    case {verify, cert_path || config_dir(env)} do
      {nil, _dir} when is_nil(cert_path) ->
        {:ok, nil}

      {_verify, nil} ->
        error("DOCKER_TLS_VERIFY is set, but there is no directory to read certificates from")

      {_verify, dir} ->
        read_cert_dir(dir)
    end
  end

  defp tls_or_environment(tls, _env), do: {:ok, tls}

  # The user already chose SkipTLSVerify when creating the context, so following it is not a silent change.
  defp tls_or_context(nil, dir, name, docker) do
    skip_verify? = docker["SkipTLSVerify"] == true
    cert_dir = Path.join([dir, "contexts", "tls", context_digest(name), "docker"])

    cond do
      File.dir?(cert_dir) ->
        with {:ok, tls} <- read_cert_dir(cert_dir),
             do: {:ok, Keyword.put(tls, :verify, not skip_verify?)}

      skip_verify? ->
        {:ok, [verify: false]}

      true ->
        {:ok, nil}
    end
  end

  defp tls_or_context(tls, _dir, _name, _docker), do: {:ok, tls}

  defp read_cert_dir(dir) do
    if File.dir?(dir) do
      files = [cacertfile: "ca.pem", certfile: "cert.pem", keyfile: "key.pem"]

      {:ok,
       for(
         {option, name} <- files,
         path = Path.join(dir, name),
         File.regular?(path),
         do: {option, path}
       )}
    else
      error("TLS certificate directory #{dir} does not exist")
    end
  end

  defp parse_host(host, tls) do
    uri = URI.parse(host)

    case uri do
      %URI{scheme: "unix"} ->
        with_tls({:unix, String.replace_prefix(host, "unix://", "")}, tls)

      %URI{scheme: scheme} when scheme in ["tcp", "http"] ->
        parse_tcp(host, uri, tls)

      %URI{scheme: "https"} ->
        parse_tcp(host, uri, tls || [])

      %URI{scheme: "ssh"} ->
        error("ssh:// hosts are not supported yet: #{host}")

      _unknown ->
        error(
          "unsupported Docker host #{inspect(host)}, expected unix://, tcp://, http:// or https://"
        )
    end
  end

  defp parse_tcp(host, %URI{path: path}, _tls) when path not in [nil, "", "/"] do
    error("a Docker host cannot have a path: #{host}")
  end

  defp parse_tcp(host, %URI{host: address}, _tls) when address in [nil, ""] do
    error("Docker host #{inspect(host)} has no address")
  end

  defp parse_tcp(host, %URI{host: address} = uri, tls) do
    with_tls({:tcp, address, explicit_port(host, uri) || default_port(tls)}, tls)
  end

  # URI.parse/1 fills in 80 and 443, which are not the ports Docker uses.
  defp explicit_port(host, %URI{port: port}) do
    if port && host |> String.trim_trailing("/") |> String.ends_with?(":#{port}"), do: port
  end

  defp default_port(nil), do: @tcp_port
  defp default_port(_tls), do: @tls_port

  defp with_tls({:unix, path}, _tls) when path in ["", "/"],
    do: error("the unix:// host has no path to a socket")

  defp with_tls(endpoint, nil), do: {:ok, {endpoint, []}}

  defp with_tls({:tcp, host, port}, tls),
    do: with({:ok, tls} <- ssl_options(tls), do: {:ok, {{:tls, host, port}, tls}})

  defp with_tls({:unix, _path} = endpoint, _tls), do: {:ok, {endpoint, []}}

  defp ssl_options(tls) do
    {verify?, files} = Keyword.pop(tls, :verify, true)
    missing = Enum.find(files, fn {_option, path} -> not File.regular?(path) end)

    cond do
      missing ->
        error("TLS file #{elem(missing, 1)} does not exist")

      Keyword.has_key?(files, :certfile) != Keyword.has_key?(files, :keyfile) ->
        incomplete_client_cert_error()

      verify? ->
        {:ok, [verify: :verify_peer] ++ files}

      true ->
        {:ok, [verify: :verify_none] ++ files}
    end
  end

  defp incomplete_client_cert_error do
    error("a TLS client certificate needs both a certificate (cert.pem) and a key (key.pem)")
  end

  defp config_dir(env) do
    case {fetch_env(env, "DOCKER_CONFIG"), fetch_env(env, "HOME")} do
      {nil, nil} -> nil
      {nil, home} -> Path.join(home, ".docker")
      {dir, _home} -> dir
    end
  end

  defp context_digest(name), do: :sha256 |> :crypto.hash(name) |> Base.encode16(case: :lower)

  # An empty variable counts as unset, as it does for the Docker CLI.
  defp fetch_env(env, name) do
    case env do
      %{^name => value} when value != "" -> value
      _unset -> nil
    end
  end

  defp file_error(path, reason), do: error("cannot read #{path}: #{:file.format_error(reason)}")

  defp error(message), do: {:error, %ConfigError{message: message}}
end
