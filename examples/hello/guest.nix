{ modulesPath, pkgs, ... }:

let
  webRoot = pkgs.runCommand "kar-hello-www" { } ''
    mkdir -p "$out"
    printf 'v1\n' > "$out/index.html"
    cp "$out/index.html" "$out/ready"
  '';
in
{
  imports = [ "${modulesPath}/profiles/minimal.nix" ];
  system.stateVersion = "26.05";
  networking.hostName = "hello";
  nix.enable = false;
  console.enable = false;
  boot.kernelParams = [ "systemd.getty_auto=no" "systemd.show_status=error" ];

  systemd.services.hello = {
    description = "Serve the kar hello fixture";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      DynamicUser = true;
      ExecStart = "${pkgs.busybox}/bin/httpd -f -p 8080 -h ${webRoot}";
    };
  };

  # Emit guest evidence on the private virtio console without enabling a login.
  systemd.services.kar-boot-evidence = {
    wantedBy = [ "multi-user.target" ];
    after = [ "hello.service" "systemd-networkd.service" ];
    path = [ pkgs.coreutils pkgs.util-linux pkgs.iproute2 pkgs.systemd ];
    serviceConfig = {
      Type = "oneshot";
      StandardOutput = "tty";
      StandardError = "tty";
      TTYPath = "/dev/console";
    };
    script = ''
      echo 'kar guest boot evidence'
      id -u
      findmnt --mountpoint /nix/store --output TARGET,SOURCE,FSTYPE,OPTIONS
      if probe=$(mktemp /nix/store/.kar-write-probe.XXXXXXXX); then
        rm "$probe"
        echo 'unexpected writable store'
        exit 1
      fi
      cat /proc/cmdline
      cat /run/systemd/network/*eth0.network
      ip -4 address show dev eth0
      systemctl show -p InitRDTimestampMonotonic -p UserspaceTimestampMonotonic
      systemctl show -p Id -p InactiveExitTimestampMonotonic -p ActiveEnterTimestampMonotonic \
        -p ExecMainStartTimestampMonotonic hello.service systemd-networkd.service firewall.service \
        sysinit.target basic.target
      systemctl list-units --failed --no-legend --no-pager
      echo 'end kar guest boot evidence'
    '';
  };
}
