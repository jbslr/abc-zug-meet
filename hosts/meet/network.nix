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
  # Replaces NetworkManager's automatic "Wired connection 1" (which stays as
  # a fallback with lower priority): DHCP as before, plus the second address.
  networking.networkmanager.ensureProfiles.profiles.uplink = {
    connection = {
      id = "uplink";
      type = "ethernet";
      interface-name = "enp1s0";
      autoconnect = true;
      autoconnect-priority = 100;
    };
    ipv4 = {
      method = "auto";
      address1 = "${jitsiIp}/32";
    };
    ipv6.method = "auto";
  };

  # Tell the videobridge which address to announce to clients, instead of
  # having it ask a public STUN server.
  services.jitsi-videobridge.nat = {
    localAddress = jitsiIp;
    publicAddress = jitsiIp;
  };
}
