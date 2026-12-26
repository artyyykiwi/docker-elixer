# Connecting

`DockerElixir.connect/1` finds the daemon, agrees on an API version with it, and returns a client:

```elixir
{:ok, client} = DockerElixir.connect()
```

The client is plain data. It holds no open connection and no process, so any number of processes can use the same one.
Each call opens its own connection.

## Where it connects to

The first of these that is set wins, as with the Docker CLI:

1. the `:host` or `:context` option
2. the `DOCKER_HOST` environment variable
3. the `DOCKER_CONTEXT` environment variable
4. the current context of the Docker CLI
5. the socket at `/var/run/docker.sock`

Docker Desktop, Colima and rootless Docker set up a context, so they work without options. Hosts that start with
`ssh://` are not supported yet. Forward the socket instead:

```console
$ ssh -N -L /tmp/remote-docker.sock:/var/run/docker.sock user@host
```

```elixir
{:ok, client} = DockerElixir.connect(host: "unix:///tmp/remote-docker.sock")
```

> #### Access to the daemon is root access {: .warning}
>
> Anyone who can talk to a Docker daemon can take over its host. Never expose a daemon over TCP without TLS and
> client certificates, and do not build container settings from user input without checking them.

## TLS

```elixir
{:ok, client} =
  DockerElixir.connect(
    host: "tcp://docker.example.com:2376",
    tls: [cacertfile: "ca.pem", certfile: "cert.pem", keyfile: "key.pem"]
  )
```

`DOCKER_TLS_VERIFY` and `DOCKER_CERT_PATH` work too. The certificate of the daemon is always verified, unless you pass
`tls: [verify: false]`.

## API versions

The client supports API versions 1.44 (Docker 25) to 1.57, and uses the highest one that the daemon supports too. An
older daemon would silently ignore options that it does not know, so those return a `DockerElixir.VersionError`
instead. Keys inside a request body, such as `"HostConfig"`, are not checked.

Pass `:api_version` to skip the negotiation. `connect/1` then sends no request, and does not notice a daemon that is
down.

## Timeouts

`:connect_timeout` is 5 seconds. `:receive_timeout` is 60 seconds, and limits the wait for the *next piece* of a
response, not for all of it. Calls that can be silent for long, such as `DockerElixir.Container.wait/3`, have no limit.

The timeouts are fields of the client, so you can change them for one call:

```elixir
DockerElixir.Image.build(%{client | receive_timeout: :infinity}, context, tags: ["app"])
```
