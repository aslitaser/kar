{ microvm }:
{ nixpkgs, system, modules, readiness }:

let
  guest = nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [
      "${microvm}/nixos-modules/microvm"
      {
        microvm = {
          hypervisor = "cloud-hypervisor";
          storeOnDisk = false;
          writableStoreOverlay = null;
          machineId = null; # Each boot gets its own identity.
          shares = [{
            proto = "virtiofs";
            tag = "ro-store";
            source = "/nix/store";
            mountPoint = "/nix/.ro-store";
            readOnly = true;
          }];
        };

        networking.useDHCP = false;
        networking.useNetworkd = true;
        networking.usePredictableInterfaceNames = false;
        networking.firewall.allowedTCPPorts = [ readiness.port ];

        # Stage 2 turns ip= into a .network file before networkd sees eth0.
        systemd.additionalUpstreamSystemUnits = [ "systemd-network-generator.service" ];
        systemd.services.systemd-network-generator.wantedBy = [ "sysinit.target" ];
      }
    ] ++ modules;
  };
  inherit (guest) config pkgs;
  vm = config.microvm;
  linuxTarget = pkgs.stdenv.hostPlatform.linux-kernel.target;
  kernel = {
    aarch64-linux = "${vm.kernel.out}/${linuxTarget}";
    x86_64-linux = "${vm.kernel.dev}/vmlinux";
  }.${system};
  manifest = {
    version = 1;
    inherit system readiness kernel;
    initrd = vm.initrdPath;
    guestSystem = toString config.system.build.toplevel;
    kernelArgs = [ "console=hvc0" "reboot=t" "panic=-1" ] ++ vm.kernelParams;
  };
in
assert nixpkgs.lib.assertMsg
  (builtins.isInt readiness.port && readiness.port > 0 && readiness.port <= 65535
    && builtins.isString readiness.path && builtins.match "/[A-Za-z0-9/_.~-]*" readiness.path != null)
  "mkGuest requires an HTTP readiness port (1..65535) and an absolute path of unreserved characters and slashes";
assert nixpkgs.lib.assertMsg
  (builtins.all (arg: builtins.match "[^[:cntrl:]]+" arg != null
    && builtins.match "(.*[[:space:]])?ip=.*" arg == null) vm.kernelParams)
  "mkGuest kernel arguments must be nonempty, contain no control characters and leave ip= to the instance launcher";
pkgs.writeTextFile {
  name = "kar-guest-${config.networking.hostName}";
  destination = "/share/kar/manifest.json";
  text = builtins.toJSON manifest + "\n";
}
