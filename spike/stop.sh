#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=common.sh
source "$(dirname "$0")/common.sh"

[[ $# == 1 ]] || die "usage: stop.sh INSTANCE"
init_instance "$1"
if [[ ! -d $dir ]]; then
    printf '%s has no spike allocation\n' "$name"
    exit 0
fi

check_unit "$vmm_unit"
check_unit "$fs_unit"
if [[ -e /sys/class/net/$tap ]]; then
    check_link_owner "$tap" "kar-spike:$name"
fi
if unit_loaded "$vmm_unit"; then
    # Allow the guest to power off, then ask systemd to finish stopping the unit.
    if [[ -S $dir/vmm.sock ]]; then
        curl --noproxy '*' --silent --max-time 1 --unix-socket "$dir/vmm.sock" \
            -X PUT http://localhost/api/v1/vm.power-button >/dev/null || true
        for ((i=0; i<20; i++)); do
            systemctl is-active --quiet "$vmm_unit" || break
            sleep .1
        done
    fi
    if unit_loaded "$vmm_unit"; then
        systemctl stop "$vmm_unit" || ! unit_loaded "$vmm_unit"
    fi
fi
if unit_loaded "$fs_unit"; then
    systemctl stop "$fs_unit" || ! unit_loaded "$fs_unit"
fi
if [[ -e /sys/class/net/$tap ]]; then
    ip link delete dev "$tap"
fi
# Other instances share the bridge. Only remove our own, empty bridge.
if [[ -d /sys/class/net/$bridge/bridge && $(cat "/sys/class/net/$bridge/ifalias") == kar-spike ]] &&
   ! compgen -G "/sys/class/net/$bridge/brif/*" >/dev/null; then
    ip link delete dev "$bridge" type bridge
fi
rm -rf -- "$dir"
rmdir --ignore-fail-on-non-empty -- "$root"
printf 'stopped %s\n' "$name"
