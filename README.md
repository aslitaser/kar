# kar

kar is an early-stage project for running NixOS microVMs on a single Linux host. The idea is to give kar a flake reference, build a Nix closure, and boot it with a network address. The store path identifies what runs and gives you a way to roll back. The workflow needs neither a Dockerfile nor an image registry.

The CLI and daemon are placeholders. A manual spike builds a small NixOS HTTP guest and boots it on Linux with KVM. The [boot report](docs/spike-boot.md) gives the commands, measurements, and limitations.

With Nix and flakes enabled, these commands check the workspace and run the CLI.

```sh
nix flake check
nix develop -c cargo run --locked -p kar
```

Licensed under [Apache-2.0](LICENSE).
