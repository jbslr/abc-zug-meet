# Network of meet.abc-zug.info (Hetzner Cloud, NBG1).
#
# - 159.69.32.253: the server's primary IPv4, assigned by DHCP.
# - 195.201.249.77: an additional IPv4 (meet.abc-zug.info points here),
#   added statically on top of DHCP.
# Both are /32s; Hetzner's gateway 172.31.1.1 comes from DHCP. There is no
# NAT, so Jitsi's media and TURN use the addresses directly.
let
  jitsiIp = "195.201.249.77";
in
{
  # The connection is a keyfile in /etc, so it exists when NetworkManager
  # starts and wins over the automatic "Wired connection 1" (which NM then
  # does not create). networking.networkmanager.ensureProfiles is not used:
  # it adds profiles only after NM has already activated its DHCP default,
  # and NM does not switch over, so the second address was lost on reboot.
  # NM wants keyfiles to be root-only, hence a copied file with mode 0600.
  environment.etc."NetworkManager/system-connections/uplink.nmconnection" = {
    mode = "0600";
    text = ''
      [connection]
      id=uplink
      uuid=5f0c1c52-7f1e-4b8e-9c55-2d1b7a3c9e41
      type=ethernet
      interface-name=enp1s0
      autoconnect=true
      autoconnect-priority=100

      [ethernet]

      [ipv4]
      method=auto
      address1=${jitsiIp}/32

      [ipv6]
      method=auto
      addr-gen-mode=stable-privacy
    '';
  };

  # Tell the videobridge which address to announce to clients, instead of
  # having it ask a public STUN server.
  services.jitsi-videobridge.nat = {
    localAddress = jitsiIp;
    publicAddress = jitsiIp;
  };
}
