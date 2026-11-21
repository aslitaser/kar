{
  description = "kar microVM platform";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    crane.url = "github:ipetkov/crane";
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { nixpkgs, crane, rust-overlay, ... }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ];
      perSystem = system:
        let
          pkgs = import nixpkgs {
            inherit system;
            overlays = [ rust-overlay.overlays.default ];
          };
          toolchain = pkgs.rust-bin.fromRustupToolchainFile ./rust-toolchain.toml;
          craneLib = (crane.mkLib pkgs).overrideToolchain toolchain;
          common = {
            pname = "kar";
            version = (builtins.fromTOML (builtins.readFile ./Cargo.toml)).workspace.package.version;
            src = craneLib.cleanCargoSource ./.;
            strictDeps = true;
            cargoExtraArgs = "--locked --workspace --all-features";
          };
          cargoArtifacts = craneLib.buildDepsOnly common;
          # buildPackage also runs cargo test with the same workspace flags.
          package = craneLib.buildPackage (common // { inherit cargoArtifacts; });
        in
        {
          packages.default = package;
          checks = {
            tests = package;
            fmt = craneLib.cargoFmt (common // { cargoExtraArgs = "--all"; });
            clippy = craneLib.cargoClippy (common // {
              inherit cargoArtifacts;
              cargoClippyExtraArgs = "--all-targets -- -D warnings";
            });
          };
          devShells.default = craneLib.devShell {
            packages = [
              pkgs.cargo-nextest
              pkgs.cargo-expand
              pkgs.sqlite
            ] ++ pkgs.lib.optionals pkgs.stdenv.hostPlatform.isLinux [
              pkgs.cloud-hypervisor
              pkgs.virtiofsd
            ];
          };
        };
    in
    nixpkgs.lib.genAttrs [ "packages" "checks" "devShells" ] (
      output: nixpkgs.lib.genAttrs systems (system: (perSystem system).${output})
    );
}
