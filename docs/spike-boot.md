# Booting a kar guest by hand

Two NixOS instances from the same store path served `v1` on separate addresses through a read-only host store. Ten warm, single-instance boots on nested ARM KVM had a **156.594 s median** from launch to HTTP 200. The one-second boot target remains open. Killing one instance's virtiofsd broke its service while its VMM still reported `Running`.

## Warm boot measurements

On November 21, 2026, from **13:35:12 to 14:01:48 UTC**, the Linux host launched and stopped the same package ten times, sequentially, at `10.231.137.20`. Each fresh guest had one vCPU and 512 MiB of shared RAM. The host kept its Nix closure and page cache warm. The script uses the host monotonic clock, starting immediately before dispatching the VMM with `systemd-run` and stopping after reading the first HTTP 200 response body. It polls with a 10 ms pause between attempts and a 250 ms connection timeout. Build, bridge/TAP setup, starting virtiofsd, diagnostics after readiness, and shutdown are outside the interval. Exploratory launches and a run interrupted by a script edit were excluded. All ten reported launches used the final script.

| Min | Median | Max |
| ---: | ---: | ---: |
| 153.601 s | 156.594 s | 179.418 s |

In run order, seconds rounded to three decimals were `155.257, 161.345, 154.392, 157.930, 154.101, 153.601, 154.740, 158.939, 164.496, 179.418`.

### Where the time went

| Measured interval | Median across 10 | Source |
| --- | ---: | --- |
| Kernel start to initrd systemd | 6.175 s | Guest systemd monotonic timestamps |
| Initrd systemd to stage 2 | 23.313 s | Guest systemd monotonic timestamps |
| Stage 2 to firewall process start | 23.766 s | Guest manager and unit timestamps |
| Firewall process start to unit active | 63.648 s | Guest `firewall.service`, a oneshot before `network-pre.target` |
| Networkd process start to unit active | 8.438 s | Guest `systemd-networkd.service` |
| VMM process start to first console bytes | 13.301 s | Linux host observed console growth at 50 ms intervals |

The hello process started at a median guest uptime of 118.776 s. Its service entered the active state about 68 ms after process start. The workload and network startup overlap. Host and guest timestamps use separate clocks, so the table rows do not form an additive breakdown of the host HTTP time.

### What could shorten the boot

1. **Shorten the guest's path to a configured NIC.** The stock firewall is a oneshot ordered before `network-pre.target`. Its generated shell script starts separate IPv4/IPv6 tools for many rules. Its 63.648 s median overlaps other startup work. In a separate, single launch with only `networking.nftables.enable = true` added to the example, the same port remained permitted and the host received `v1` after **157.800 s**. That is inside the reference range. The web process started earlier (104.503 s guest uptime) but networkd started at 127.178 s. Changing the firewall backend alone showed no end-to-end gain in this trial. Trace the prerequisites for networkd and when eth0 actually acquires the address before removing or reordering units. [Pinned iptables module](https://github.com/NixOS/nixpkgs/blob/ab5c18fdedfc8f9bbc9d773f10a540790e2787a7/nixos/modules/services/networking/firewall-iptables.nix) · [Pinned nftables module](https://github.com/NixOS/nixpkgs/blob/ab5c18fdedfc8f9bbc9d773f10a540790e2787a7/nixos/modules/services/networking/firewall-nftables.nix)
2. **Reduce early guest work.** The generic ARM kernel file is about 62 MiB and the initrd about 20 MiB. Stage 2 starts at a median of 29.383 s guest uptime. A guest-specific initrd with only the boot-critical devices, virtiofs support and required activation work is a candidate for comparison. The elapsed interval includes device discovery, mounting and activation. Bytes alone do not explain it.
3. **Measure the same closure on native ARM KVM.** In a sample with the launch still in progress, the VMM's single vCPU thread had consumed about 133 CPU-seconds, versus about 2 for virtiofsd. Native KVM would isolate the cost of nesting. Any gain from avoiding nesting or changing memory backing remains unmeasured. Neither the ten-run benchmark nor the single nftables comparison establishes bare-metal or x86 performance.

The comparison guest is reproducible by adding `{ networking.nftables.enable = true; }` to the example's `modules` list alongside `./guest.nix` while keeping its lockfile. Its package in this lab was `/nix/store/crn5gdj75b9yp94s37nx1b0sva7hp1kd-kar-guest-hello`. It ran after all ten reference launches. The final cleanup at 14:04:30 UTC again found zero matching units, interfaces, sockets and processes.

## Reproduce the lab

The Linux host for this experiment was an aarch64 Ubuntu 24.04.5 VM with kernel 6.8.0-147-generic and systemd 255. Lima 2.3.0 ran it through VZ with six vCPUs and 8 GiB of memory on an Apple M4 Pro running macOS 26.7.3. The provisioning check opened `/dev/kvm`, read API version 12 and created and closed a VM descriptor before installing Nix 2.36.0. Only the project directory was shared read-write into Lima.

On macOS, from the checkout, start and enter the lab. The reusable template pins the Ubuntu image by digest and checks the Nix installer checksum. [Lima VZ](https://lima-vm.io/docs/config/vmtype/vz/) · [Lima nested virtualization setting](https://github.com/lima-vm/lima/blob/v2.3.0/templates/default.yaml)

```sh
limactl start --name=kar-spike --param repo="$PWD" dev/lima.yaml
limactl shell --workdir=/work/kar kar-spike
```

Run the following commands **inside Linux**. The example's flake lock selects the guest inputs. The root flake lock selects the host tools, including Cloud Hypervisor 53.1 and virtiofsd 1.13.3. Keep the build’s `result` symlink in place until both instances stop so Nix retains the closure. The host bridge uses `10.231.137.1/24`. Before setup, Lima's only directly connected IPv4 subnet was `192.168.5.0/24`. The scripts check for an overlapping route before creating the bridge.

```sh
nix build ./examples/hello#web
nix build .#spike-tools -o /tmp/kar-spike-tools
export PATH="/tmp/kar-spike-tools/bin:$PATH"
manifest=result/share/kar/manifest.json
sudo env PATH="$PATH" ./spike/boot.sh "$manifest" alpha 10.231.137.10
sudo env PATH="$PATH" ./spike/boot.sh "$manifest" beta 10.231.137.11
curl --noproxy '*' http://10.231.137.10:8080/ready
curl --noproxy '*' http://10.231.137.11:8080/ready
sudo ./spike/stop.sh alpha
sudo ./spike/stop.sh beta
```

## Package and launch arguments

The final `aarch64-linux` build produced `/nix/store/6ssg1mqzalggy8z4ass40cshp3292hjy-kar-guest-hello`. Its version 1 manifest declares port 8080 and path `/ready`. Nix reported a transitive closure of 885.5 MiB and three direct store references, the Linux 6.18.64 kernel, initrd and NixOS system. The package contains no instance address. The daemon can obtain exactly these inputs by building the package under the user's lock. [Example flake](../examples/hello/flake.nix) · [Guest helper](../lib/mkGuest.nix)

Here are the final arguments for `alpha`, with shell variables for the literal paths and command line. The `ip=` token is the only instance-specific addition to the manifest's arguments. The spike starts separate transient services with `Type=exec`, `TimeoutStopSec=3s` and `--collect`. It waits for the backend socket before launching the VMM. These commands run under those units through the scripts. [Pinned microvm.nix runner](https://github.com/microvm-nix/microvm.nix/blob/d70265960646e506757f8364e8585c17a06050e7/lib/runners/cloud-hypervisor.nix) · [Cloud Hypervisor 53.1 filesystem guide](https://github.com/cloud-hypervisor/cloud-hypervisor/blob/v53.1/docs/fs.md)

```bash
dir=/run/kar-spike/alpha
kernel=/nix/store/8bnyp3l8vrrzknizwg1h96cvh0piviqj-linux-6.18.64/Image
initrd=/nix/store/pn4klwsz9104ci48np5gk28bxb3g3av4-initrd-linux-6.18.64/initrd
system=/nix/store/2w3w3fj0ahpn2p3jxqwbmbvld53d8c3d-nixos-system-hello-26.05.20261120.ab5c18f
cmdline="console=hvc0 reboot=t panic=-1 8250.nr_uarts=1 systemd.getty_auto=no systemd.show_status=error root=fstab loglevel=4 net.ifnames=0 lsm=landlock,yama,bpf init=$system/init ip=10.231.137.10::10.231.137.1:255.255.255.0::eth0:none"

virtiofsd --socket-path="$dir/fs.sock" --shared-dir=/nix/store --readonly --cache=auto

cloud-hypervisor --cpus boot=1 --memory size=512M,shared=on \
  --kernel "$kernel" --initramfs "$initrd" --cmdline "$cmdline" \
  --console "file=$dir/serial.log" --serial off --api-socket "path=$dir/vmm.sock" \
  --fs "tag=ro-store,socket=$dir/fs.sock" --net "tap=kt-alpha,mac=02:4b:41:52:00:0a"
```

## What the guest observed

A systemd oneshot service in the hello fixture ran as UID 0 and printed to its private console. The service read the mount table, then attempted to create a new file with a unique name inside the store. Both the underlying store mount and the service's mount view showed read-only access. The host started virtiofsd with `--readonly` for the export. The guest used ephemeral writable space elsewhere. [Evidence service](../examples/hello/guest.nix)

```text
0
TARGET     SOURCE   FSTYPE   OPTIONS
/nix/store ro-store virtiofs ro,relatime
/nix/store ro-store virtiofs ro,nosuid,nodev,relatime
mktemp: failed to create file via template ‘/nix/store/.kar-write-probe.XXXXXXXX’: Read-only file system
```

The guest uses the stable NIC name `eth0` (`net.ifnames=0`). The helper sets `networking.useDHCP = false`, enables networkd and includes the upstream `systemd-network-generator.service` in stage 2, wanted by `sysinit.target`. That service translates `ip=` from the kernel command line into `/run/systemd/network/70-eth0.network`. For `gamma` the file contained `Name=eth0`, `DHCP=no`, `Address=10.231.137.12/24` and `Gateway=10.231.137.1`. Networkd applies the address asynchronously. An early `ip -4 address` in the evidence service could still be empty after generation of the file. The host HTTP probe verifies both the address and the workload. [Guest module](../lib/mkGuest.nix) · [systemd network generator](https://www.freedesktop.org/software/systemd/man/latest/systemd-network-generator.service.html)

## Two instances, backend loss, and stop

At 13:31 UTC on November 21, 2026, both running instances referenced the manifest under `6ssg1mqzalggy8z4ass40cshp3292hjy-kar-guest-hello`. Concurrent requests from the Linux host to `10.231.137.10:8080/ready` and `10.231.137.12:8080/ready` each returned HTTP 200 with body `v1`. The instances used separate TAPs, MACs, control sockets and virtiofsd units. Running the same `boot.sh` command again for `alpha` preserved VMM invocation `09aec07854e44ab888be0242fe23d0a2`.

At 13:31:47 UTC, `sudo systemctl kill --signal=SIGKILL --kill-whom=main kar-spike-alpha-fs.service` killed the backend. systemd recorded `status=9/KILL`, reaped the unit and subsequently reported `LoadState=not-found`. Alpha's VMM remained active at PID 15241. Its API returned `Running` throughout three observations over the next 19 seconds. Each HTTP probe of alpha timed out after two seconds with zero response bytes. Gamma answered all three control requests with `v1` and HTTP 200. The observation establishes loss of this store-backed service. Whether a workload that serves entirely from memory would keep answering is untested.

Stop requests guest shutdown through the VMM socket, issues a bounded systemd stop if necessary, then stops virtiofsd and removes the TAP and runtime directory. The last instance also removes the shared bridge. Stopping each instance twice succeeded, including the one with the dead backend. At 13:32:13 UTC the following checks found zero matching units, network links, Unix sockets, VMM processes or backend processes. `/run/kar-spike` was absent. The outer Lima VM and its Nix store remain available for development.

```sh
systemctl list-units --all --no-legend 'kar-spike-*.service'
ip -o link show | grep -E ': (kt-|kar-spike)'
sudo ss -xapH | grep -F /run/kar-spike/
ps -eo pid,comm | awk '$2 ~ /^cloud-hypervis|^virtiofsd/'
test ! -e /run/kar-spike
```

## Differences from the draft

- The upstream ARM runner uses a PL011 serial console. The first reproduction booted and served HTTP, but produced a serial-getty timeout for `/dev/ttyAMA0`. The final headless fixture uses `console=hvc0` with Cloud Hypervisor's virtio-console file backend, disables automatic gettys and shows systemd errors on the console. The evidence service still prints there. These changes remove the irrelevant login failure. Their individual latency effects were not isolated.
- Declaring networkd alone was insufficient on this pinned NixOS. The guest module explicitly adds the stage-2 network generator. Its output supplies the address and route, with no host DHCP service or per-instance config file.
- A live VMM can report `Running` throughout loss of its store backend. Recovery must inspect both transient units and check workload readiness, then retire the broken instance before reusing the address. Unloading a failed `--collect` unit can leave only its journal as evidence.
- An initial bridge created with an inline alias came back without that alias on this host. The spike now creates the bridge, explicitly labels it, and unwinds creation if labeling fails. This allowed a second instance to reuse the verified kar bridge.
