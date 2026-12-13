# Single-VM smoke test. Run with: nix build .#checks.x86_64-linux.vm
#
# Keycloak is not part of the test, and ACME/TURN are disabled (no internet).
# It checks that the stack starts with token auth, that the adapter is wired
# into nginx and redirects to Keycloak, and that the branding is served.
{ self }:
{ pkgs, lib, ... }:

let
  hostName = "meet.test";
  background = ../assets/welcome-background.png;
in
{
  name = "abc-zug-jitsi";

  nodes.machine =
    { ... }:
    {
      imports = [ self.nixosModules.default ];

      virtualisation.memorySize = 4096;
      networking.hosts."127.0.0.1" = [ hostName ];

      environment.etc."jitsi-test/jwt-secret".text = "test-secret-not-for-production";

      services.abc-zug-jitsi = {
        enable = true;
        inherit hostName;
        keycloak = {
          url = "https://sso.example.org";
          realm = "test";
          clientId = "jitsi";
        };
        jwt.secretFile = "/etc/jitsi-test/jwt-secret";
        turn.enable = false;
      };

      services.nginx.virtualHosts.${hostName} = {
        enableACME = lib.mkForce false;
        forceSSL = lib.mkForce false;
      };
    };

  testScript = ''
    machine.wait_for_unit("jitsi-meet-init-secrets.service")
    machine.wait_for_unit("prosody.service")
    machine.wait_for_unit("jicofo.service")
    machine.wait_for_unit("jitsi-videobridge2.service")
    machine.wait_for_unit("jitsi-keycloak-adapter.service")
    machine.wait_for_unit("nginx.service")
    machine.wait_for_open_port(5280)
    machine.wait_for_open_port(9000)

    with subtest("prosody uses token auth on the main host, anonymous on guest"):
        machine.succeed("grep -q 'authentication = \"token\"' /run/prosody/prosody.cfg.lua")
        machine.succeed("grep -q 'allow_empty_token = false' /run/prosody/prosody.cfg.lua")
        machine.succeed("grep -q 'Credential(\"jitsi-jwt-secret\"' /run/prosody/prosody.cfg.lua")
        machine.fail("grep -q 'test-secret-not-for-production' /run/prosody/prosody.cfg.lua")
        modules = machine.succeed("prosodyctl shell module list ${hostName} 2>&1")
        assert "auth_token" in modules, modules
        guest = machine.succeed("prosodyctl shell module list guest.${hostName} 2>&1")
        assert "auth_anonymous" in guest, guest

    with subtest("jicofo requires authentication to create conferences"):
        conf = machine.succeed(
            "cat $(systemctl show -p Environment jicofo.service | grep -o '/nix/store/[a-z0-9]*-jicofo.conf' | head -1)"
        )
        assert "login-url" in conf and "XMPP" in conf, conf

    with subtest("adapter is healthy and redirects to Keycloak"):
        machine.succeed("curl -sf http://127.0.0.1:9000/health | grep -q healthy")
        loc = machine.succeed(
            "curl -s -o /dev/null -w '%{redirect_url}' 'http://${hostName}/oidc/redirect?path=/someroom'"
        )
        assert loc.startswith("https://sso.example.org/realms/test/protocol/openid-connect/auth?client_id=jitsi"), loc
        assert "prompt=none" in loc, loc

    with subtest("room URLs without token try silent SSO first"):
        machine.succeed("curl -sf http://${hostName}/someroom | grep -q '/oidc/redirect'")
        machine.succeed("curl -sf 'http://${hostName}/someroom?oidc=unauthorized' | grep -q 'app.bundle.min.js'")
        machine.succeed("curl -sf http://${hostName}/static/oidc-adapter.html | grep -q '/oidc/tokenize'")

    with subtest("config.js contains the ported settings"):
        cfg = machine.succeed("curl -sf http://${hostName}/config.js")
        for needle in [
            "guest.${hostName}",
            "/oidc/auth?path=%2F{room}",
            '"hideExtraJoinButtons"',
        ]:
            assert needle in cfg, needle

    with subtest("custom welcome background is served"):
        machine.succeed("curl -sf -o /tmp/bg.png http://${hostName}/images/welcome-background.png")
        machine.succeed("cmp /tmp/bg.png ${background}")
  '';
}
