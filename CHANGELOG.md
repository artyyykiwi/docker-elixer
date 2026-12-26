# Changelog

This project follows [Semantic Versioning](https://semver.org).

## 0.1.0

First release.

- `DockerElixir.connect/1` finds the daemon through options, `DOCKER_*` variables, Docker contexts or the default
  socket, over unix sockets, TCP and TLS. It supports the API versions 1.44 to 1.57.
- `DockerElixir.run/3` runs a container until it ends, and returns its output.
- Modules for all resources of the Engine API: containers, execs, images, registries, networks, volumes, plugins, the
  system, and swarms with their nodes, services, tasks, secrets and configs.
- Lazy streams for logs, events, stats, progress messages and archives.
- `DockerElixir.Session` for two-way connections to a process in a container.
