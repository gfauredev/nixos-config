{
  lib,
  c,
  check,
  isLive,
  ...
}: # Kernel hardening sysctls, firmware, and memory performance (every host, live ISO included)
let
  sysctl = c.boot.kernel.sysctl;
in
check ((sysctl."kernel.kptr_restrict" or 0) == 2) "kernel.kptr_restrict must be 2"
++ check ((sysctl."kernel.dmesg_restrict" or 0) == 1) "kernel.dmesg_restrict must be 1"
++ check ((sysctl."kernel.yama.ptrace_scope" or 0) >= 1) "kernel.yama.ptrace_scope must be >= 1"
++ check (
  (sysctl."kernel.unprivileged_bpf_disabled" or 0) == 1
) "kernel.unprivileged_bpf_disabled must be 1"
++ check ((sysctl."net.core.bpf_jit_harden" or 0) == 2) "net.core.bpf_jit_harden must be 2"
++ check ((sysctl."kernel.kexec_load_disabled" or 0) == 1) "kernel.kexec_load_disabled must be 1"
++ check ((sysctl."fs.suid_dumpable" or 1) == 0) "fs.suid_dumpable must be 0"
++ check ((sysctl."fs.protected_fifos" or 0) == 2) "fs.protected_fifos must be 2"
++ check ((sysctl."fs.protected_regular" or 0) == 2) "fs.protected_regular must be 2"
++ check ((sysctl."dev.tty.legacy_tiocsti" or 1) == 0) "dev.tty.legacy_tiocsti must be 0"
++ check ((sysctl."net.ipv4.tcp_syncookies" or 0) == 1) "net.ipv4.tcp_syncookies must be 1"
++ check (
  (sysctl."net.ipv4.conf.all.accept_redirects" or 1) == 0
  && (sysctl."net.ipv6.conf.all.accept_redirects" or 1) == 0
  && (sysctl."net.ipv4.conf.all.send_redirects" or 1) == 0
) "ICMP redirects must be disabled (accept and send)"
++ check (
  (sysctl."net.ipv4.conf.all.accept_source_route" or 1) == 0
  && (sysctl."net.ipv6.conf.all.accept_source_route" or 1) == 0
) "IPv4/IPv6 source routing must be disabled"
++ check (lib.all (m: builtins.elem m c.boot.blacklistedKernelModules) [
  "rds"
  "rxrpc"
  "sctp"
  "tipc"
]) "rarely used network protocols must be blacklisted (loadable by any local process)"
++ check (lib.all (m: builtins.elem m c.boot.blacklistedKernelModules) [
  "sch_drr"
  "sch_ets"
  "sch_hfsc"
  "sch_multiq"
  "sch_qfq"
]) "unused traffic schedulers must be blacklisted (loadable by any user in a network namespace)"
++ check (lib.hasInfix "install algif_aead " c.boot.extraModprobeConfig) "algif_aead must be blocked by an install rule (blacklisting only covers aliases)"
++ check c.hardware.enableRedistributableFirmware "hardware.enableRedistributableFirmware must be true (Wi-Fi, Bluetooth, GPU firmware)"
++ lib.optionals (!isLive) (
  check (builtins.elem "zswap.enabled=1" (
    c.boot.kernelParams or [ ]
  )) "machines must enable zswap (zswap.enabled=1)"
  ++ check (
    (sysctl."vm.page-cluster" or 3) == 0
  ) "machines must set vm.page-cluster = 0 for zswap/NVMe"
)
