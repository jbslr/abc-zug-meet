# Host hardening for meet.abc-zug.info.
#
# Deliberately not used:
# - the nixpkgs "hardened" profile: its allocator and kernel settings break
#   the Java (jicofo, videobridge) and V8 (Keycloak adapter) runtimes.
# - fail2ban: SSH accepts keys only, and OpenSSH's built-in PerSourcePenalties
#   already slows down brute force. A ban could lock out the admins, and root
#   has no password for the Hetzner console.
# - lockKernelModules: the nftables firewall loads modules after boot.
{ lib, ... }:

{
  # ------------------------------------------------------------------ SSH
  services.openssh.settings = {
    PermitRootLogin = "prohibit-password";
    PasswordAuthentication = false;
    KbdInteractiveAuthentication = false;
    AllowUsers = [ "root" ];
    X11Forwarding = false;
    AllowAgentForwarding = false;
    AllowTcpForwarding = false;
    AllowStreamLocalForwarding = false;
    MaxAuthTries = 3;
    LoginGraceTime = 30;
    ClientAliveInterval = 300;
    ClientAliveCountMax = 2;
  };

  # ------------------------------------------------------- users and sudo
  # All accounts are declared here. Root logs in with SSH keys only; its
  # password stays locked, as it is today.
  users.mutableUsers = false;
  # Only root exists, so sudo is not needed (one setuid binary less).
  security.sudo.enable = false;
  nix.settings.allowed-users = [ "root" ];
  nix.channel.enable = false; # the host is managed by this flake

  # ------------------------------------------------------------- firewall
  networking.nftables.enable = true;

  # --------------------------------------------------------------- kernel
  security.protectKernelImage = true; # no kexec, no hibernation

  boot.kernel.sysctl = {
    # Hide kernel pointers, restrict debugging interfaces.
    "kernel.kptr_restrict" = 2;
    "kernel.yama.ptrace_scope" = 2;
    "kernel.sysrq" = 0;
    "net.core.bpf_jit_harden" = 2;
    "dev.tty.ldisc_autoload" = 0;
    "fs.protected_fifos" = 2;
    "fs.protected_regular" = 2;
    "fs.suid_dumpable" = 0;

    # Network: no redirects or source routing; this host is not a router.
    "net.ipv4.conf.all.accept_redirects" = 0;
    "net.ipv4.conf.default.accept_redirects" = 0;
    "net.ipv4.conf.all.secure_redirects" = 0;
    "net.ipv4.conf.default.secure_redirects" = 0;
    "net.ipv4.conf.all.send_redirects" = 0;
    "net.ipv4.conf.default.send_redirects" = 0;
    "net.ipv4.conf.all.accept_source_route" = 0;
    "net.ipv4.conf.default.accept_source_route" = 0;
    "net.ipv6.conf.all.accept_redirects" = 0;
    "net.ipv6.conf.default.accept_redirects" = 0;
    "net.ipv6.conf.all.accept_source_route" = 0;
    "net.ipv6.conf.default.accept_source_route" = 0;
    "net.ipv4.conf.all.log_martians" = 1;
    "net.ipv4.tcp_rfc1337" = 1;
  };

  # Rarely used network protocols and file systems with a history of bugs.
  boot.blacklistedKernelModules = [
    "dccp"
    "sctp"
    "rds"
    "tipc"
    "n-hdlc"
    "ax25"
    "netrom"
    "x25"
    "rose"
    "decnet"
    "econet"
    "af_802154"
    "ipx"
    "appletalk"
    "psnap"
    "p8023"
    "p8022"
    "can"
    "atm"
    "cramfs"
    "freevxfs"
    "jffs2"
    "hfs"
    "hfsplus"
    "udf"
  ];

  # ----------------------------------------------------------- core dumps
  # Crashing services would otherwise leave their memory, including the
  # Jitsi and Keycloak secrets, in /var/lib/systemd/coredump.
  systemd.coredump.settings.Coredump = {
    Storage = "none";
    ProcessSizeMax = 0;
  };

  # ------------------------------------------------------- nginx defaults
  services.nginx = {
    recommendedTlsSettings = lib.mkDefault true;
    recommendedOptimisation = lib.mkDefault true;
    recommendedGzipSettings = lib.mkDefault true;
  };
}
