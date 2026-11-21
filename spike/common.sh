# Shared by boot.sh and stop.sh. Call as root inside the Linux host.
die() { printf 'kar spike: %s\n' "$*" >&2; exit 1; }

init_instance() {
    [[ $(uname -s) == Linux && $EUID == 0 ]] || die "run with sudo inside the Linux VM"
    name=$1
    [[ $name =~ ^[a-z][a-z0-9-]{0,11}$ ]] || die "use 1–12 lowercase letters, digits or hyphens, starting with a letter"

    umask 077
    # Hold a stable inode while creating or removing the spike's runtime directory.
    exec 9</run/lock
    flock -x 9
    root=/run/kar-spike
    if [[ -e $root || -L $root ]]; then
        [[ -d $root && ! -L $root && $(stat -c '%u:%a' "$root") == 0:700 ]] ||
            die "unsafe runtime directory $root"
    fi

    dir="$root/$name"
    tap="kt-$name"
    bridge=kar-spike0
    gateway=10.231.137.1
    fs_unit="kar-spike-$name-fs.service"
    vmm_unit="kar-spike-$name-vmm.service"
}

unit_loaded() {
    local state
    # systemctl show may exit nonzero and still report LoadState=not-found.
    state=$(systemctl show --property=LoadState --value "$1") || [[ $state == not-found ]] || die "cannot query $1"
    [[ $state != not-found ]]
}

check_unit() {
    local unit=$1
    if unit_loaded "$unit"; then
        [[ $(systemctl show --property=Transient --value "$unit") == yes &&
           $(systemctl show --property=Description --value "$unit") == "kar spike $unit" ]] ||
            die "refusing to operate on unrelated unit $unit"
    fi
}

check_link_owner() {
    [[ -r /sys/class/net/$1/ifalias && $(cat "/sys/class/net/$1/ifalias") == "$2" ]] ||
        die "refusing to operate on unrelated interface $1"
}
