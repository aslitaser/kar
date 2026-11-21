# kar

kar is an early-stage project for running NixOS microVMs on a single Linux host. The idea is to give kar a flake reference, build a Nix closure, and boot it with a network address. The store path identifies what runs and gives you a way to roll back. The workflow needs neither a Dockerfile nor an image registry.

Today the CLI and daemon each print a startup message and exit. Building guest closures and booting VMs are future milestones.

With Nix and flakes enabled, these commands check the workspace and run the CLI.

```sh
nix flake check
nix develop -c cargo run --locked -p kar
```

See the [design](docs/DESIGN.md) for the proposed lifecycle and open decisions, the [roadmap](docs/ROADMAP.md) for runnable milestones, and [development instructions](CLAUDE.md) for the build and test commands.

Licensed under [Apache-2.0](LICENSE).
