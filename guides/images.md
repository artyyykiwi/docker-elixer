# Images and registries

## Pulling

```elixir
:ok = DockerElixir.Image.pull(client, "alpine:3.22")
```

Without a tag, `latest` is pulled. `DockerElixir.run/3` pulls a missing image by itself, but
`DockerElixir.Container.create/3` does not.

## Credentials

The library does not read the credentials that `docker login` stores. Pass them to the calls that need them:

```elixir
auth = %{
  "username" => "jane",
  "password" => System.fetch_env!("REGISTRY_TOKEN"),
  "serveraddress" => "ghcr.io"
}

:ok = DockerElixir.Image.pull(client, "ghcr.io/jane/app:1.0", auth: auth)
```

`DockerElixir.System.auth/2` checks whether credentials are valid.

## Building

The build context is a tar archive with the `Dockerfile` and all files that it uses. Erlang can create one:

```elixir
files = for path <- ["Dockerfile", "app.sh"], do: {to_charlist(path), to_charlist(Path.join("app", path))}
:ok = :erl_tar.create("context.tar", files)

{:ok, image_id} =
  DockerElixir.Image.build(client, File.stream!("context.tar", 65_536),
    build_args: %{"VERSION" => "1.0"},
    tags: ["app:1.0"]
  )
```

`.dockerignore` is a feature of the Docker CLI, so leave out what you do not want to send.

> #### Classic builder only {: .info}
>
> Builds use the classic builder of the daemon. Features of BuildKit, such as `RUN --mount` and secrets, are not
> available.

A `RUN` step that prints nothing for 60 seconds runs into the receive timeout. See
[Connecting](connecting.md#timeouts) to raise it.
