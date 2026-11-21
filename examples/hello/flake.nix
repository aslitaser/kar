{
  description = "A kar guest that serves v1 over HTTP";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    kar.url = "path:../..";
    kar.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { nixpkgs, kar, ... }: {
    packages = nixpkgs.lib.genAttrs [ "aarch64-linux" "x86_64-linux" ] (system: {
      web = kar.lib.mkGuest {
        inherit nixpkgs system;
        modules = [ ./guest.nix ];
        readiness = { port = 8080; path = "/ready"; };
      };
    });
  };
}
