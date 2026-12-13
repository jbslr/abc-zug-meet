# Public address of meet.abc-zug.info (Hetzner Cloud, NBG1).
#
# Hetzner Cloud attaches the public IPv4 directly to the VM as a /32. The
# gateway 172.31.1.1 is the same for every cloud server and reached on-link.
# There is no NAT, so Jitsi's media and TURN use this address directly.
let
  ipv4 = "195.201.249.77";
  gateway = "172.31.1.1";
in
{
  # Static NetworkManager profile instead of DHCP. No interface-name is set,
  # so it binds to the VM's only ethernet NIC whatever it is called.
  networking.networkmanager.ensureProfiles.profiles.public = {
    connection = {
      id = "public";
      type = "ethernet";
      autoconnect = true;
      autoconnect-priority = 100;
    };
    ipv4 = {
      method = "manual";
      address1 = "${ipv4}/32";
      # The gateway is outside the /32: first a direct route to it, then the default route.
      route1 = "${gateway}/32";
      route2 = "0.0.0.0/0,${gateway}";
      dns = "185.12.64.1;185.12.64.2;"; # Hetzner's resolvers
    };
    ipv6.method = "auto";
  };

  # Tell the videobridge its address instead of having it discover it through a
  # public STUN server. Local and public are equal because there is no NAT.
  services.jitsi-videobridge.nat = {
    localAddress = ipv4;
    publicAddress = ipv4;
  };
}
