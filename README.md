![DockerElixir](assets/banner.png)

# DockerElixir

An Elixir client for the [Docker Engine API](https://docs.docker.com/reference/api/engine/). Run containers, build
images, follow logs and manage swarms from Elixir.

> This is a community project. It is not affiliated with Docker, Inc.

```elixir
{:ok, client} = DockerElixir.connect()

{:ok, %{stdout: "hello\n"}} =
  DockerElixir.run(client, %{"Image" => "alpine", "Cmd" => ["echo", "hello"]})
```

- **Covers the API.** 105 of the 108 operations of API 1.57, checked against the official specification.
- **Lazy streams** for logs, events, stats, pulls and builds. They read at your pace and close their connection.
- **Interactive sessions** with the processes in a container, with or without a terminal.
- **No processes and no global configuration.** A client is plain data, and you choose the concurrency.
- **Finds your daemon** like the Docker CLI does: environment variables, contexts, unix sockets, TCP and TLS.
- **Two small runtime dependencies**: Mint and NimbleOptions.

## Installation

The package is not on Hex yet. Until then, install it from GitHub:

```elixir
def deps do
  [
    {:docker_elixir, github: "artyyykiwi/docker-elixer"}
  ]
end
```

It needs Elixir 1.18 or later, and Docker 25 or later (API 1.44).

## Usage

Start a container, and look at its logs:

```elixir
alias DockerElixir.{Container, Image}

:ok = Image.pull(client, "nginx:alpine")

{:ok, %{"Id" => id}} =
  Container.create(
    client,
    %{
      "Image" => "nginx:alpine",
      "HostConfig" => %{"PortBindings" => %{"80/tcp" => [%{"HostPort" => "8080"}]}}
    },
    name: "web"
  )

:ok = Container.start(client, id)
{:ok, frames} = Container.logs(client, "web", tail: 10)

:ok = Container.stop(client, "web", timeout: 5)
:ok = Container.delete(client, "web")
```

Docker's JSON is passed through unchanged, as maps with string keys. The
[API reference](https://docs.docker.com/reference/api/engine/) describes all of them. Options are Elixir keywords, and
misspelled ones raise.

Follow the output of a container until it stops:

```elixir
client
|> Container.stream_logs!("web", follow: true)
|> Enum.each(fn {_stream, data} -> IO.write(data) end)
```

Functions return `{:ok, value}`, `:ok` or `{:error, exception}`. Each has a variant that raises instead:

```elixir
case Container.inspect(client, "web") do
  {:ok, %{"State" => %{"Status" => status}}} -> status
  {:error, %DockerElixir.APIError{reason: :not_found}} -> "missing"
end

%{"State" => %{"Status" => status}} = Container.inspect!(client, "web")
```

There is more in the guides:

- [Connecting](guides/connecting.md): hosts, contexts, TLS, API versions and timeouts
- [Streaming](guides/streaming.md): logs, events, progress, large files and interactive sessions
- [Images and registries](guides/images.md): credentials and builds

## Coverage

Not supported: BuildKit builds, `ssh://` hosts, and the deprecated `/session` and `/grpc` endpoints.

<details>
<summary>Container (24 of 25)</summary>

- [x] `ContainerList`: `Container.list/2`
- [x] `ContainerCreate`: `Container.create/3`
- [x] `ContainerInspect`: `Container.inspect/3`
- [x] `ContainerTop`: `Container.top/3`
- [x] `ContainerLogs`: `Container.logs/3`, `Container.stream_logs!/3`
- [x] `ContainerChanges`: `Container.changes/2`
- [x] `ContainerExport`: `Container.export/2`, `Container.stream_export!/2`
- [x] `ContainerStats`: `Container.stats/3`, `Container.stream_stats!/2`
- [x] `ContainerResize`: `Container.resize/3`
- [x] `ContainerStart`: `Container.start/3`
- [x] `ContainerStop`: `Container.stop/3`
- [x] `ContainerRestart`: `Container.restart/3`
- [x] `ContainerKill`: `Container.kill/3`
- [x] `ContainerUpdate`: `Container.update/3`
- [x] `ContainerRename`: `Container.rename/3`
- [x] `ContainerPause`: `Container.pause/2`
- [x] `ContainerUnpause`: `Container.unpause/2`
- [x] `ContainerAttach`: `Container.attach/3`
- [ ] `ContainerAttachWebsocket`: same as `ContainerAttach`, for browsers
- [x] `ContainerWait`: `Container.wait/3`
- [x] `ContainerDelete`: `Container.delete/3`
- [x] `ContainerArchiveInfo`: `Container.archive_info/3`
- [x] `ContainerArchive`: `Container.archive/3`, `Container.stream_archive!/3`
- [x] `PutContainerArchive`: `Container.put_archive/5`
- [x] `ContainerPrune`: `Container.prune/2`

</details>

<details>
<summary>Exec (4 of 4)</summary>

- [x] `ContainerExec`: `Exec.create/3`
- [x] `ExecStart`: `Exec.start/3`, `Exec.start_detached/2`
- [x] `ExecResize`: `Exec.resize/3`
- [x] `ExecInspect`: `Exec.inspect/2`

</details>

<details>
<summary>Image (16 of 16)</summary>

- [x] `ImageList`: `Image.list/2`
- [x] `ImageBuild`: `Image.build/3`, `Image.stream_build!/3`
- [x] `BuildPrune`: `Image.build_prune/2`
- [x] `ImageCreate`: `Image.pull/3`, `Image.stream_pull!/3`, `Image.import_image/3`
- [x] `ImageInspect`: `Image.inspect/3`
- [x] `ImageAttestations`: `Image.attestations/3`
- [x] `ImageHistory`: `Image.history/3`
- [x] `ImagePush`: `Image.push/3`, `Image.stream_push!/3`
- [x] `ImageTag`: `Image.tag/3`
- [x] `ImageDelete`: `Image.delete/3`
- [x] `ImageSearch`: `Image.search/3`
- [x] `ImagePrune`: `Image.prune/2`
- [x] `ImageCommit`: `Image.commit/3`
- [x] `ImageGet`: `Image.get/3`, `Image.stream_get!/3`
- [x] `ImageGetAll`: `Image.get_all/3`, `Image.stream_get_all!/3`
- [x] `ImageLoad`: `Image.load/3`, `Image.stream_load!/3`

</details>

<details>
<summary>Distribution (1 of 1)</summary>

- [x] `DistributionInspect`: `Distribution.inspect/3`

</details>

<details>
<summary>Network (7 of 7)</summary>

- [x] `NetworkList`: `Network.list/2`
- [x] `NetworkInspect`: `Network.inspect/3`
- [x] `NetworkDelete`: `Network.delete/2`
- [x] `NetworkCreate`: `Network.create/2`
- [x] `NetworkConnect`: `Network.connect/4`
- [x] `NetworkDisconnect`: `Network.disconnect/4`
- [x] `NetworkPrune`: `Network.prune/2`

</details>

<details>
<summary>Volume (6 of 6)</summary>

- [x] `VolumeList`: `Volume.list/2`
- [x] `VolumeCreate`: `Volume.create/2`
- [x] `VolumeInspect`: `Volume.inspect/2`
- [x] `VolumeUpdate`: `Volume.update/4`
- [x] `VolumeDelete`: `Volume.delete/3`
- [x] `VolumePrune`: `Volume.prune/2`

</details>

<details>
<summary>System (6 of 7)</summary>

- [x] `SystemAuth`: `System.auth/2`
- [x] `SystemInfo`: `System.info/1`
- [x] `SystemVersion`: `System.version/1`
- [x] `SystemPing`: `System.ping/1`
- [ ] `SystemPingHead`: same as `SystemPing`
- [x] `SystemEvents`: `System.stream_events!/2`
- [x] `SystemDataUsage`: `System.data_usage/2`

</details>

<details>
<summary>Swarm (7 of 7)</summary>

- [x] `SwarmInspect`: `Swarm.inspect/1`
- [x] `SwarmInit`: `Swarm.init/2`
- [x] `SwarmJoin`: `Swarm.join/2`
- [x] `SwarmLeave`: `Swarm.leave/2`
- [x] `SwarmUpdate`: `Swarm.update/4`
- [x] `SwarmUnlockkey`: `Swarm.unlock_key/1`
- [x] `SwarmUnlock`: `Swarm.unlock/2`

</details>

<details>
<summary>Node (4 of 4)</summary>

- [x] `NodeList`: `Node.list/2`
- [x] `NodeInspect`: `Node.inspect/2`
- [x] `NodeDelete`: `Node.delete/3`
- [x] `NodeUpdate`: `Node.update/4`

</details>

<details>
<summary>Service (6 of 6)</summary>

- [x] `ServiceList`: `Service.list/2`
- [x] `ServiceCreate`: `Service.create/3`
- [x] `ServiceInspect`: `Service.inspect/3`
- [x] `ServiceDelete`: `Service.delete/2`
- [x] `ServiceUpdate`: `Service.update/5`
- [x] `ServiceLogs`: `Service.logs/3`, `Service.stream_logs!/3`

</details>

<details>
<summary>Task (3 of 3)</summary>

- [x] `TaskList`: `Task.list/2`
- [x] `TaskInspect`: `Task.inspect/2`
- [x] `TaskLogs`: `Task.logs/3`, `Task.stream_logs!/3`

</details>

<details>
<summary>Secret (5 of 5)</summary>

- [x] `SecretList`: `Secret.list/2`
- [x] `SecretCreate`: `Secret.create/2`
- [x] `SecretInspect`: `Secret.inspect/2`
- [x] `SecretDelete`: `Secret.delete/2`
- [x] `SecretUpdate`: `Secret.update/4`

</details>

<details>
<summary>Config (5 of 5)</summary>

- [x] `ConfigList`: `SwarmConfig.list/2`
- [x] `ConfigCreate`: `SwarmConfig.create/2`
- [x] `ConfigInspect`: `SwarmConfig.inspect/2`
- [x] `ConfigDelete`: `SwarmConfig.delete/2`
- [x] `ConfigUpdate`: `SwarmConfig.update/4`

</details>

<details>
<summary>Plugin (11 of 11)</summary>

- [x] `PluginList`: `Plugin.list/2`
- [x] `GetPluginPrivileges`: `Plugin.get_privileges/3`
- [x] `PluginPull`: `Plugin.pull/4`
- [x] `PluginInspect`: `Plugin.inspect/2`
- [x] `PluginDelete`: `Plugin.delete/3`
- [x] `PluginEnable`: `Plugin.enable/3`
- [x] `PluginDisable`: `Plugin.disable/3`
- [x] `PluginUpgrade`: `Plugin.upgrade/5`
- [x] `PluginCreate`: `Plugin.create/3`
- [x] `PluginPush`: `Plugin.push/3`
- [x] `PluginSet`: `Plugin.set/3`

</details>

<details>
<summary>Session (0 of 1)</summary>

- [ ] `Session`: deprecated

</details>

## Development

```console
$ mix deps.get
$ mix test                    # needs no Docker
$ mix test --include docker   # also runs tests against your Docker daemon
$ mix check                   # everything that CI runs
```

The tests with a real daemon label what they create with `docker_elixir.test=true`, and remove it afterwards. They pull
the `busybox:stable` image and keep it.

## License

See [LICENSE](LICENSE).
