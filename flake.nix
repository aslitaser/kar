{
  description = "kar microVM platform";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    microvm = {
      url = "github:microvm-nix/microvm.nix/d70265960646e506757f8364e8585c17a06050e7";
      # Only the guest modules are needed. Evaluate them with the caller's nixpkgs.
      flake = false;
    };
    crane.url = "github:ipetkov/crane";
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { nixpkgs, microvm, crane, rust-overlay, ... }:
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
          packages = { default = package; } // pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
            spike-tools = pkgs.buildEnv {
              name = "kar-spike-tools";
              paths = [ pkgs.cloud-hypervisor pkgs.virtiofsd pkgs.jq pkgs.iproute2 pkgs.curl pkgs.util-linux pkgs.coreutils ];
              pathsToLink = [ "/bin" ];
            };
          };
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
    ) // {
      lib.mkGuest = import ./lib/mkGuest.nix { inherit microvm; };
    };
}
