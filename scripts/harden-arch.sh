#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-apply}"
SYSCTL_FILE=/etc/sysctl.d/99-legenddots-hardening.conf
AUDIT_RULES=/etc/audit/rules.d/legenddots.rules
NFTABLES_FILE=/etc/nftables.conf

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
info() { printf ':: %s\n' "$*"; }
ok() { printf 'ok  %s\n' "$*"; }

if [[ $EUID -eq 0 ]]; then
    SUDO=()
else
    command -v sudo >/dev/null || die "sudo is required"
    SUDO=(sudo)
fi

require_arch() {
    [[ -r /etc/os-release ]] || die "cannot read /etc/os-release"
    source /etc/os-release
    [[ ${ID:-} == arch || ${ID_LIKE:-} == *arch* ]] || die "this script supports Arch Linux only"
}

backup_file() {
    local file=$1
    [[ -e $file ]] || return 0
    local backup_dir=/var/lib/legenddots/backups
    "${SUDO[@]}" mkdir -p "$backup_dir"
    if [[ ! -e $backup_dir/$(basename "$file") ]]; then
        "${SUDO[@]}" cp -a "$file" "$backup_dir/$(basename "$file")"
    fi
}

verify() {
    require_arch
    info "Verifying Arch hardening"

    if [[ -e $SYSCTL_FILE ]]; then
        ok "sysctl policy present: $SYSCTL_FILE"
    else
        printf 'missing: %s\n' "$SYSCTL_FILE"
    fi

    if [[ -e $NFTABLES_FILE ]]; then
        ok "nftables policy present: $NFTABLES_FILE"
    else
        printf 'missing: %s\n' "$NFTABLES_FILE"
    fi

    if [[ -e $AUDIT_RULES ]]; then
        ok "audit rules present: $AUDIT_RULES"
    else
        printf 'missing: %s\n' "$AUDIT_RULES"
    fi

    if grep -qi apparmor /sys/kernel/security/lsm 2>/dev/null; then
        ok "AppArmor active"
    else
        printf 'warning: AppArmor is not active; add apparmor=1 to the bootloader parameters\n'
    fi

    if systemctl is-active --quiet nftables.service; then
        ok "nftables service active"
    else
        printf 'warning: nftables service inactive\n'
    fi

    if systemctl is-active --quiet auditd.service; then
        ok "auditd service active"
    else
        printf 'warning: auditd service inactive\n'
    fi

    if systemctl is-active --quiet apparmor.service; then
        ok "apparmor service active"
    else
        printf 'warning: apparmor service inactive\n'
    fi

    "${SUDO[@]}" nft list ruleset 2>/dev/null || true
}

apply() {
    require_arch

    info "Installing hardening packages"
    "${SUDO[@]}" pacman -S --needed --noconfirm apparmor audit nftables

    backup_file "$SYSCTL_FILE"
    backup_file "$AUDIT_RULES"
    backup_file "$NFTABLES_FILE"

    info "Installing conservative kernel sysctls"
    "${SUDO[@]}" tee "$SYSCTL_FILE" >/dev/null <<'EOF'
# legenddots hardening
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
kernel.unprivileged_bpf_disabled = 1
kernel.unprivileged_userns_clone = 0
kernel.yama.ptrace_scope = 1

net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv6.conf.all.accept_source_route = 0
net.ipv6.conf.default.accept_source_route = 0
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1
net.ipv4.tcp_syncookies = 1
EOF
    "${SUDO[@]}" sysctl --system >/dev/null

    info "Installing nftables default-deny inbound policy"
    cat >/tmp/legenddots-nftables.conf <<'EOF'
#!/usr/nft -f

flush ruleset

table inet filter {
    chain input {
        type filter hook input priority filter; policy drop;

        iifname "lo" accept
        ct state invalid drop
        ct state established,related accept

        ip protocol icmp accept
        ip6 nexthdr ipv6-icmp accept
    }

    chain forward {
        type filter hook forward priority filter; policy drop;
    }

    chain output {
        type filter hook output priority filter; policy accept;
    }
}
EOF
    "${SUDO[@]}" install -m 0644 /tmp/legenddots-nftables.conf "$NFTABLES_FILE"
    rm -f /tmp/legenddots-nftables.conf

    info "Installing baseline audit rules"
    "${SUDO[@]}" install -d -m 0750 /etc/audit/rules.d
    "${SUDO[@]}" tee "$AUDIT_RULES" >/dev/null <<'EOF'
-w /etc/passwd -p wa -k identity
-w /etc/shadow -p wa -k identity
-w /etc/group -p wa -k identity
-w /etc/gshadow -p wa -k identity
-w /etc/sudoers -p wa -k identity
-w /etc/sudoers.d/ -p wa -k identity
-w /etc/ssh/sshd_config -p wa -k sshd_config
-a always,exit -F arch=b64 -S execve -k exec
-a always,exit -F arch=b64 -S mount,umount2 -k mounts
-a always,exit -F arch=b64 -S unlink,unlinkat,rename,renameat -k delete
EOF

    info "Loading and enabling security services"
    "${SUDO[@]}" nft -c -f "$NFTABLES_FILE"
    "${SUDO[@]}" nft -f "$NFTABLES_FILE"
    "${SUDO[@]}" systemctl enable --now nftables.service
    "${SUDO[@]}" systemctl enable --now apparmor.service auditd.service
    "${SUDO[@]}" augenrules --load 2>/dev/null || true

    ok "Hardening files installed"
    printf '\n'
    printf 'IMPORTANT: AppArmor requires a kernel boot parameter and a reboot.\n'
    printf 'Add this to the bootloader: apparmor=1 lsm=landlock,lockdown,yama,integrity,apparmor\n'
    printf 'The nftables policy drops inbound traffic except loopback and established connections.\n'
    printf 'Run: bash %s --verify\n' "$(realpath "$0")"
}

case "$MODE" in
    apply|--apply) apply ;;
    verify|--verify) verify ;;
    *)
        die "usage: $0 [--apply|--verify]"
        ;;
esac
