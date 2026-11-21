#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=common.sh
source "$(dirname "$0")/common.sh"

[[ $# == 3 ]] || die "usage: boot.sh MANIFEST INSTANCE IP"
init_instance "$2"
ip_addr=$3
[[ $ip_addr =~ ^10\.231\.137\.([1-9][0-9]{0,2})$ ]] || die "IP must belong to 10.231.137.0/24"
octet=${BASH_REMATCH[1]}
(( octet >= 2 && octet <= 254 )) || die "the requested IP is reserved"
printf -v mac '02:4b:41:52:00:%02x' "$octet"

manifest=$(realpath -e -- "$1")
[[ $manifest == /nix/store/* && -f $manifest ]] || die "use the manifest from a built Nix store output"
system="$(uname -m)-linux"
jq -e --arg system "$system" '
    .version == 1 and .system == $system and
    ([.kernel, .initrd, .guestSystem] | all(type == "string" and startswith("/nix/store/"))) and
    (.kernelArgs | type == "array" and all(type == "string" and
      test("^[^[:cntrl:]]+$") and (test("(^|[[:space:]])ip=") | not))) and
    ([.kernelArgs[] | select(startswith("init="))] == ["init=" + .guestSystem + "/init"]) and
    (.readiness.port | type == "number" and floor == . and . >= 1 and . <= 65535) and
    (.readiness.path | type == "string" and test("^/[A-Za-z0-9/_.~-]*$"))
' "$manifest" >/dev/null || die "invalid or incompatible guest manifest for $system"
kernel=$(jq -r .kernel "$manifest")
initrd=$(jq -r .initrd "$manifest")
guest_system=$(jq -r .guestSystem "$manifest")
# The GC root for the built package must retain all three referenced artifacts.
store_object() {
    local suffix=${1#/nix/store/}
    printf '/nix/store/%s\n' "${suffix%%/*}"
}
closure=$(nix-store --query --requisites "$(store_object "$manifest")")
for file in "$kernel" "$initrd" "$guest_system/init"; do
    resolved=$(realpath -e -- "$file") || die "missing store artifact: $file"
    [[ -f $resolved && $resolved == /nix/store/* ]] || die "expected a Nix store file: $file"
    grep -Fxq -- "$(store_object "$resolved")" <<< "$closure" || die "artifact outside the guest closure: $file"
done
baseline=$(jq -r '.kernelArgs | join(" ")' "$manifest")
cmdline="$baseline ip=$ip_addr::$gateway:255.255.255.0::eth0:none"
port=$(jq -r .readiness.port "$manifest")
path=$(jq -r .readiness.path "$manifest")
url="http://$ip_addr:$port$path"

# Resolve these before handing commands to systemd, whose PATH differs from ours.
vmm=$(realpath -e "$(command -v cloud-hypervisor)") || die "put the spike-tools output on PATH"
virtiofsd=$(realpath -e "$(command -v virtiofsd)") || die "put the spike-tools output on PATH"
[[ $vmm == /nix/store/* && $virtiofsd == /nix/store/* ]] || die "use the pinned Nix binaries"
[[ -c /dev/kvm && -c /dev/net/tun ]] || die "KVM and TUN/TAP are required"

check_unit "$vmm_unit"
check_unit "$fs_unit"
if [[ -d $dir ]]; then
    [[ -f $dir/ip && -f $dir/manifest && $(<"$dir/ip") == "$ip_addr" && $(<"$dir/manifest") == "$manifest" ]] ||
        die "$name already has a different or incomplete allocation"
    if systemctl is-active --quiet "$vmm_unit" && systemctl is-active --quiet "$fs_unit" &&
       [[ $(curl --noproxy '*' -s -o /dev/null -w '%{http_code}' --max-time 2 "$url") == 200 ]]; then
        printf '%s already serves %s\n' "$name" "$url"
        exit 0
    fi
    die "$name has an incomplete boot; inspect $dir/serial.log, then run stop.sh $name"
fi
if unit_loaded "$vmm_unit" || unit_loaded "$fs_unit" || [[ -e /sys/class/net/$tap ]]; then
    die "resource name already in use for $name"
fi
for reservation in "$root"/*/ip; do
    [[ ! -f $reservation || $(<"$reservation") != "$ip_addr" ]] || die "$ip_addr is already reserved"
done

create_bridge=false
if [[ -e /sys/class/net/$bridge ]]; then
    check_link_owner "$bridge" kar-spike
    [[ -d /sys/class/net/$bridge/bridge ]] || die "$bridge is not a bridge"
    ip -o -4 address show dev "$bridge" | grep -Fq " $gateway/24 " || die "unexpected bridge address"
else
    # Do not shadow a more specific host route or hijack an existing private subnet.
    ip -j -4 route show table all | python3 -c '
import ipaddress, json, sys
subnet = ipaddress.ip_network("10.231.137.0/24")
for route in json.load(sys.stdin):
    dst = route.get("dst", "default")
    if dst not in ("default", "0.0.0.0/0") and subnet.overlaps(ipaddress.ip_network(dst, strict=False)):
        sys.exit(f"kar spike subnet overlaps host route {dst}")
'
    create_bridge=true
fi

# Record the allocation before changing the network so stop.sh can unwind a failed setup.
mkdir -p "$root"
mkdir "$dir"
printf '%s\n' "$ip_addr" > "$dir/ip"
printf '%s\n' "$manifest" > "$dir/manifest"
if "$create_bridge"; then
    ip link add name "$bridge" type bridge
    if ! ip link set dev "$bridge" alias kar-spike; then
        ip link delete dev "$bridge" type bridge
        die "failed to label $bridge"
    fi
    ip address add "$gateway/24" dev "$bridge"
    ip link set dev "$bridge" up
fi
ip tuntap add dev "$tap" mode tap
if ! ip link set dev "$tap" alias "kar-spike:$name"; then
    ip tuntap del dev "$tap" mode tap
    die "failed to label $tap"
fi
ip link set dev "$tap" master "$bridge"
ip link set dev "$tap" up

run=(systemd-run --quiet --collect --service-type=exec --property=TimeoutStopSec=3s --expand-environment=no)
"${run[@]}" --unit="$fs_unit" --description="kar spike $fs_unit" -- "$virtiofsd" \
    --socket-path="$dir/fs.sock" --shared-dir=/nix/store --readonly --cache=auto
for ((i=0; i<200; i++)); do
    [[ ! -S $dir/fs.sock ]] || break
    systemctl is-active --quiet "$fs_unit" || die "virtiofsd exited; inspect journalctl -u $fs_unit"
    sleep .025
done
[[ -S $dir/fs.sock ]] || die "timed out waiting for virtiofsd"
launch=("${run[@]}" --unit="$vmm_unit" --description="kar spike $vmm_unit" -- "$vmm"
    --cpus boot=1 --memory size=512M,shared=on --kernel "$kernel" --initramfs "$initrd"
    --cmdline "$cmdline" --console "file=$dir/serial.log" --serial off --api-socket "path=$dir/vmm.sock"
    --fs "tag=ro-store,socket=$dir/fs.sock" --net "tap=$tap,mac=$mac")
printf '%q ' "${launch[@]}" > "$dir/launch.args"
printf '\n' >> "$dir/launch.args"

# Run and time the same launch that is recorded above. No guest clock synchronization is needed.
python3 - "$ip_addr" "$port" "$path" "$dir" "${launch[@]}" <<'PY'
import http.client
from pathlib import Path
import subprocess
import sys
import time

address, port, path, directory = sys.argv[1:5]
started = time.monotonic_ns()
subprocess.run(sys.argv[5:], check=True)
# A nested ARM guest on Lima can spend over a minute in cold boot.
while time.monotonic_ns() - started < 300_000_000_000:
    conn = http.client.HTTPConnection(address, int(port), timeout=.25)
    try:
        conn.request("GET", path)
        response = conn.getresponse()
        if response.status == 200:
            response.read()
            elapsed = (time.monotonic_ns() - started) / 1_000_000
            Path(directory, "ready-ms").write_text(f"{elapsed:.3f}\n")
            print(f"ready {address}:{port}{path} HTTP 200 in {elapsed:.3f} ms")
            break
    except (OSError, http.client.HTTPException):
        pass
    finally:
        conn.close()
    time.sleep(.01)
else:
    sys.exit(f"readiness timed out; inspect {directory}/serial.log and the VMM unit journal")
PY
