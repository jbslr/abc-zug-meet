# Jitsi Meet on meet.abc-zug.info: the abc-zug-jitsi module, Let's Encrypt and
# the sops-nix secrets it reads.
{ config, ... }:

let
  secrets = config.sops.secrets;
in
{
  # jitsi-meet is flagged insecure in nixpkgs because it bundles libolm, which
  # only its optional end-to-end encryption uses. Bump this together with
  # flake.lock; nixpkgs names the exact version in its error message.
  nixpkgs.config.permittedInsecurePackages = [ "jitsi-meet-1.0.9365" ];

  security.acme = {
    acceptTerms = true;
    defaults.email = "letsencrypt@jensbassler.de";
  };

  # Decrypted at activation with the host's ed25519 SSH key into /run/secrets
  # (root-only). The module passes them to the services as systemd credentials.
  sops = {
    defaultSopsFile = ../../secrets/meet.yaml;
    secrets = {
      jwt_secret.restartUnits = [
        "prosody.service"
        "jitsi-keycloak-adapter.service"
      ];
      turn_secret.restartUnits = [
        "prosody.service"
        "coturn.service"
      ];
      keycloak_client_secret.restartUnits = [ "jitsi-keycloak-adapter.service" ];
    };
  };

  services.abc-zug-jitsi = {
    enable = true;
    hostName = "meet.abc-zug.info";

    keycloak = {
      url = "https://kc.abc-zug.info";
      realm = "abc-zug";
      clientId = "jitsi";
      clientSecretFile = secrets.keycloak_client_secret.path;
    };

    jwt.secretFile = secrets.jwt_secret.path;
    turn.secretFile = secrets.turn_secret.path;
  };
}
