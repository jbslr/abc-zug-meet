# services.abc-zug-jitsi: a Jitsi Meet server with Keycloak (OIDC) login
# where only authenticated users can open rooms and guests may join rooms
# that already exist.
#
# Built on the upstream NixOS module services.jitsi-meet (Prosody, Jicofo,
# Jitsi Videobridge, nginx). On top of it, this module adds:
#   - Prosody JWT ("token") auth on the main domain; anonymous guests on guest.<host>
#   - Jicofo: only authenticated users may create conferences
#   - the Nordeck Keycloak adapter (OIDC authorization-code flow -> Jitsi JWT)
#   - coturn for TURN/TURNS
#   - the ABC-Zug welcome page image and the config.js settings of the old Ansible role
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib)
    mkEnableOption
    mkOption
    mkIf
    mkMerge
    mkDefault
    mkForce
    optional
    optionalString
    types
    ;

  cfg = config.services.abc-zug-jitsi;
  host = cfg.hostName;

  adapterPkg = pkgs.callPackage ./pkgs/jitsi-keycloak-adapter.nix { };
  webPkg = pkgs.callPackage ./pkgs/jitsi-meet-branded.nix {
    jitsi-keycloak-adapter = adapterPkg;
    inherit (cfg) welcomeBackground;
  };

  absolutePath = types.addCheck types.str (lib.hasPrefix "/") // {
    description = "absolute path (as a string, so the secret is not copied into the Nix store)";
  };

  adapterProxy = {
    proxyPass = "http://127.0.0.1:${toString cfg.keycloak.adapterPort}";
    extraConfig = ''
      proxy_http_version 1.1;
      proxy_set_header X-Forwarded-For $remote_addr;
      proxy_set_header Host $host;
    '';
  };

  credDir = name: "/run/credentials/${name}.service";
  acmeDir = config.security.acme.certs.${host}.directory;

  # Recommended by the Jitsi handbook: never relay into private/special networks.
  deniedPeerRanges = [
    "0.0.0.0-0.255.255.255"
    "10.0.0.0-10.255.255.255"
    "100.64.0.0-100.127.255.255"
    "127.0.0.0-127.255.255.255"
    "169.254.0.0-169.254.255.255"
    "172.16.0.0-172.31.255.255"
    "192.0.0.0-192.0.0.255"
    "192.0.2.0-192.0.2.255"
    "192.88.99.0-192.88.99.255"
    "192.168.0.0-192.168.255.255"
    "198.18.0.0-198.19.255.255"
    "198.51.100.0-198.51.100.255"
    "203.0.113.0-203.0.113.255"
    "240.0.0.0-255.255.255.255"
    "::1"
    "64:ff9b::-64:ff9b::ffff:ffff"
    "::ffff:0.0.0.0-::ffff:255.255.255.255"
    "100::-100::ffff:ffff:ffff:ffff"
    "2001::-2001:1ff:ffff:ffff:ffff:ffff:ffff:ffff"
    "2002::-2002:ffff:ffff:ffff:ffff:ffff:ffff:ffff"
    "fc00::-fdff:ffff:ffff:ffff:ffff:ffff:ffff:ffff"
    "fe80::-febf:ffff:ffff:ffff:ffff:ffff:ffff:ffff"
  ];
in
{
  options.services.abc-zug-jitsi = {
    enable = mkEnableOption "the ABC-Zug Jitsi Meet server";

    hostName = mkOption {
      type = types.str;
      example = "meet.example.org";
      description = "Public FQDN of the Jitsi instance. DNS must point here; a Let's Encrypt certificate is requested for it.";
    };

    welcomeBackground = mkOption {
      type = types.path;
      default = ./assets/welcome-background.png;
      description = "Image shown in the header of the welcome page.";
    };

    openFirewall = mkOption {
      type = types.bool;
      default = true;
      description = "Open HTTP(S), the videobridge media port (10000/udp) and, if enabled, the TURN ports.";
    };

    keycloak = {
      url = mkOption {
        type = types.strMatching "https?://[^/]+";
        example = "https://sso.example.org";
        description = "Origin of the Keycloak server, without a path or trailing slash.";
      };

      internalUrl = mkOption {
        type = types.nullOr (types.strMatching "https?://[^/]+");
        default = null;
        description = "Keycloak origin used for server-to-server calls, if the public `url` is not reachable from this host.";
      };

      realm = mkOption {
        type = types.str;
        example = "abc-zug";
        description = "Keycloak realm containing the users who may open rooms.";
      };

      clientId = mkOption {
        type = types.str;
        default = "jitsi";
        description = "OIDC client ID registered in Keycloak.";
      };

      clientSecretFile = mkOption {
        type = types.nullOr absolutePath;
        default = null;
        example = "/run/secrets/jitsi-oidc-client-secret";
        description = ''
          File containing the OIDC client secret (confidential client).
          Leave `null` for a public client (client authentication off in Keycloak).
        '';
      };

      adapterPort = mkOption {
        type = types.port;
        default = 9000;
        description = "Localhost port of the Keycloak adapter service.";
      };
    };

    jwt = {
      appId = mkOption {
        type = types.str;
        default = "abc-zug-jitsi";
        description = "JWT issuer/audience (`app_id`) shared by the adapter and Prosody.";
      };

      secretFile = mkOption {
        type = absolutePath;
        example = "/run/secrets/jitsi-jwt-secret";
        description = ''
          File containing the HS256 secret (`app_secret`) used to sign and verify
          Jitsi tokens. Generate e.g. with `openssl rand -hex 32`.
        '';
      };

      lifetime = mkOption {
        type = types.ints.positive;
        default = 3600;
        description = "Validity of an issued Jitsi token in seconds.";
      };
    };

    turn = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Run coturn on this host (STUN/TURN on 3478, TURNS on 5349) and announce it to clients.";
      };

      secretFile = mkOption {
        type = types.nullOr absolutePath;
        default = null;
        example = "/run/secrets/jitsi-turn-secret";
        description = "File containing the shared TURN REST secret (coturn `static-auth-secret`). Required if TURN is enabled.";
      };

      minPort = mkOption {
        type = types.port;
        default = 49152;
        description = "Lower bound of the TURN relay port range (UDP).";
      };

      maxPort = mkOption {
        type = types.port;
        default = 65535;
        description = "Upper bound of the TURN relay port range (UDP).";
      };

      allowedPeerIps = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "192.168.1.10" ];
        description = ''
          Exceptions to the built-in deny list of private address ranges, e.g. the
          private address of this host if the videobridge sits behind NAT.
        '';
      };
    };
  };

  config = mkIf cfg.enable (mkMerge [
    {
      assertions = [
        {
          assertion = cfg.turn.enable -> cfg.turn.secretFile != null;
          message = "services.abc-zug-jitsi.turn.secretFile must be set when TURN is enabled.";
        }
        {
          assertion = cfg.turn.minPort <= cfg.turn.maxPort;
          message = "services.abc-zug-jitsi.turn.minPort must not be greater than maxPort.";
        }
      ];

      # ---------------------------------------------------------------- Jitsi
      services.jitsi-meet = {
        enable = true;
        hostName = host;
        nginx.enable = true;
        prosody.lockdown = mkDefault true;

        # Main domain: JWT only. guest.<host>: anonymous (set up by the
        # upstream module, which also sets config.hosts.anonymousdomain).
        secureDomain = {
          enable = true;
          authentication = "token";
        };

        # Settings carried over from the Ansible role's config.js.
        config = {
          enableNoAudioDetection = true;
          enableNoisyMicDetection = true;
          channelLastN = -1;
          prejoinConfig = {
            enabled = true;
            hideDisplayName = false;
            hideExtraJoinButtons = [
              "no-audio"
              "by-phone"
            ];
          };
          # The mobile app does not work with this instance; do not advertise it.
          deeplinking.disabled = true;

          # Privacy: no requests to third parties (gravatar, callstats, ...).
          disableThirdPartyRequests = true;

          # "Log in" / "I am the host" send the user through Keycloak and back.
          tokenAuthUrl = "https://${host}/oidc/auth?path=%2F{room}&search=&hash=config.prejoinConfig.enabled%3Dfalse";

          p2p = {
            enabled = true;
            stunServers =
              if cfg.turn.enable then
                [ { urls = "stun:${host}:3478"; } ]
              else
                [ { urls = "stun:meet-jit-si-turnrelay.jitsi.net:443"; } ];
          };
        };
      };

      # The upstream option also opens TCP 4443 (ICE over TCP), which current
      # videobridges no longer listen on. Open only the media port.
      services.jitsi-videobridge.openFirewall = false;
      networking.firewall.allowedUDPPorts = mkIf cfg.openFirewall [ 10000 ];

      # Prosody: the upstream unit leaves the file system writable and has no
      # syscall filter. Prosody only writes its state and runtime directories.
      systemd.services.prosody.serviceConfig = {
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        CapabilityBoundingSet = [ "CAP_NET_BIND_SERVICE" ];
        ProtectClock = true;
        ProtectKernelLogs = true;
        ProtectProc = "invisible";
        LockPersonality = true;
        RemoveIPC = true;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
          "AF_NETLINK"
        ];
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged"
        ];
        UMask = "0027";
      };

      # -------------------------------------------------------------- Prosody
      services.prosody = {
        # Lua libraries needed by Jitsi's token auth plugin (luajwtjitsi).
        package = pkgs.prosody.override {
          withExtraLuaPackages =
            p: with p; [
              cjson
              basexx
              luaossl
              inspect
            ];
        };

        # Secrets are read at runtime from systemd credentials (Prosody 13
        # `Credential()`), so they never end up in the Nix store.
        virtualHosts.${host}.extraConfig = ''
          app_id = "${cfg.jwt.appId}"
          app_secret = Credential("jitsi-jwt-secret", "*l")
          allow_empty_token = false
        '';
      };

      systemd.services.prosody.serviceConfig.LoadCredential = [
        "jitsi-jwt-secret:${cfg.jwt.secretFile}"
      ];

      # --------------------------------------------------------------- Jicofo
      # The upstream secureDomain setup already enables XMPP auth with
      # login-url = <host>: only users authenticated on the main domain (i.e.
      # with a valid JWT) can start a conference; guests wait for them.
      services.jicofo.config.jicofo = {
        authentication = {
          enable-auto-login = false;
          authentication-lifetime = "100 milliseconds";
        };
        conference.enable-auto-owner = false;
      };

      # ---------------------------------------------------------------- nginx
      services.nginx.virtualHosts.${host} = {
        root = mkForce webPkg;
        # Security headers. No location of the Jitsi vhost sets add_header
        # itself, so these apply to every response.
        extraConfig = ''
          add_header Strict-Transport-Security "max-age=31536000" always;
          add_header X-Content-Type-Options "nosniff" always;
          add_header Referrer-Policy "same-origin" always;
        '';
        locations = {
          "= /oidc/redirect" = adapterProxy;
          "= /oidc/tokenize" = adapterProxy;
          "= /oidc/auth" = adapterProxy;
          # Room URLs without a token first try a silent Keycloak SSO
          # (prompt=none). Logged-in users come back with ?jwt=..., everyone
          # else with ?oidc=unauthorized and continues as a guest.
          "@root_path".extraConfig = mkForce ''
            if ($arg_oidc) {
              rewrite ^/(.*)$ / break;
            }
            if ($arg_jwt) {
              rewrite ^/(.*)$ / break;
            }
            rewrite ^/(.*)$ /static/oidc-redirect.html;
          '';
        };
      };

      networking.firewall.allowedTCPPorts = mkIf cfg.openFirewall [
        80
        443
      ];

      # ----------------------------------------------------- Keycloak adapter
      systemd.services.jitsi-keycloak-adapter = {
        description = "Keycloak to JWT adapter for Jitsi Meet";
        wantedBy = [ "multi-user.target" ];
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        before = [ "nginx.service" ];

        environment = {
          KEYCLOAK_ORIGIN = cfg.keycloak.url;
          KEYCLOAK_ORIGIN_INTERNAL =
            if cfg.keycloak.internalUrl != null then cfg.keycloak.internalUrl else cfg.keycloak.url;
          KEYCLOAK_REALM = cfg.keycloak.realm;
          KEYCLOAK_CLIENT_ID = cfg.keycloak.clientId;
          KEYCLOAK_MODE = "query";
          JWT_ALG = "HS256";
          JWT_HASH = "SHA-256";
          JWT_APP_ID = cfg.jwt.appId;
          JWT_EXP_SECOND = toString cfg.jwt.lifetime;
          HOSTNAME = "127.0.0.1";
          PORT = toString cfg.keycloak.adapterPort;
          DENO_DIR = "/var/cache/jitsi-keycloak-adapter";
          DENO_NO_UPDATE_CHECK = "1";
          DENO_TLS_CA_STORE = "mozilla,system";
        };

        script = ''
          JWT_APP_SECRET="$(< "$CREDENTIALS_DIRECTORY/jwt-secret")"
          export JWT_APP_SECRET
          ${optionalString (cfg.keycloak.clientSecretFile != null) ''
            KEYCLOAK_CLIENT_SECRET="$(< "$CREDENTIALS_DIRECTORY/client-secret")"
            export KEYCLOAK_CLIENT_SECRET
          ''}
          exec ${lib.getExe adapterPkg}
        '';

        serviceConfig = {
          LoadCredential = [
            "jwt-secret:${cfg.jwt.secretFile}"
          ]
          ++ optional (
            cfg.keycloak.clientSecretFile != null
          ) "client-secret:${cfg.keycloak.clientSecretFile}";
          Restart = "always";
          RestartSec = "2s";

          DynamicUser = true;
          CacheDirectory = "jitsi-keycloak-adapter";
          CapabilityBoundingSet = "";
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          ProtectClock = true;
          ProtectHostname = true;
          ProtectKernelLogs = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true;
          ProtectControlGroups = true;
          ProtectProc = "invisible";
          PrivateTmp = true;
          PrivateDevices = true;
          PrivateUsers = true;
          RestrictAddressFamilies = [
            "AF_INET"
            "AF_INET6"
            "AF_UNIX"
          ];
          RestrictNamespaces = true;
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
          LockPersonality = true;
          # V8 needs a JIT; MemoryDenyWriteExecute must stay off.
          SystemCallArchitectures = "native";
          SystemCallFilter = [
            "@system-service"
            # V8 uses memory protection keys (pkey_alloc) for its JIT code.
            "@pkey"
            "~@privileged"
          ];
          UMask = "0077";
        };
      };
    }

    # ----------------------------------------------------------------- TURN
    (mkIf cfg.turn.enable {
      services.prosody.extraConfig = ''
        external_service_secret = Credential("jitsi-turn-secret", "*l")
        external_services = {
          { type = "stun", host = "${host}", port = 3478 },
          { type = "turn", host = "${host}", port = 3478, transport = "udp", secret = true, ttl = 86400, algorithm = "turn" },
          { type = "turns", host = "${host}", port = 5349, transport = "tcp", secret = true, ttl = 86400, algorithm = "turn" }
        }
      '';

      systemd.services.prosody.serviceConfig.LoadCredential = [
        "jitsi-turn-secret:${cfg.turn.secretFile}"
      ];

      services.coturn = {
        enable = true;
        realm = host;
        use-auth-secret = true;
        # Files are handed to coturn as systemd credentials (see below), so
        # neither the secret nor the ACME key needs to be readable by turnserver.
        static-auth-secret-file = "${credDir "coturn"}/turn-secret";
        cert = "${credDir "coturn"}/cert.pem";
        pkey = "${credDir "coturn"}/key.pem";
        listening-port = 3478;
        tls-listening-port = 5349;
        min-port = cfg.turn.minPort;
        max-port = cfg.turn.maxPort;
        no-cli = true;
        extraConfig = ''
          no-multicast-peers
          no-tcp-relay
          ${lib.concatMapStringsSep "\n" (ip: "allowed-peer-ip=${ip}") cfg.turn.allowedPeerIps}
          ${lib.concatMapStringsSep "\n" (r: "denied-peer-ip=${r}") deniedPeerRanges}
        '';
      };

      systemd.services.coturn = {
        wants = [ "acme-${host}.service" ];
        after = [ "acme-${host}.service" ];
        serviceConfig.LoadCredential = [
          "turn-secret:${cfg.turn.secretFile}"
          "cert.pem:${acmeDir}/fullchain.pem"
          "key.pem:${acmeDir}/key.pem"
        ];
      };

      # Restart coturn after renewals so it picks up the new certificate.
      security.acme.certs.${host}.reloadServices = [ "coturn.service" ];

      networking.firewall = mkIf cfg.openFirewall {
        allowedTCPPorts = [
          3478
          5349
        ];
        allowedUDPPorts = [ 3478 ];
        allowedUDPPortRanges = [
          {
            from = cfg.turn.minPort;
            to = cfg.turn.maxPort;
          }
        ];
      };
    })
  ]);
}
