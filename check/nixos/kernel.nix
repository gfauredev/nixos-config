{ c, check, ... }: # Kernel hardening sysctls and firmware (every host, live ISO included)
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
++ check ((sysctl."dev.tty.legacy_tiocsti" or 1) == 0) "dev.tty.legacy_tiocsti must be 0"
++ check c.hardware.enableRedistributableFirmware "hardware.enableRedistributableFirmware must be true (Wi-Fi, Bluetooth, GPU firmware)"
