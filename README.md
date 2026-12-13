# ABC-Zug Jitsi on NixOS

A Nix flake with a NixOS module that runs a Jitsi Meet server:

- **Only members can open rooms.** People who sign in through Keycloak (OIDC) can start a meeting and become moderators.
- **Guests can only join.** Anonymous visitors can join a meeting that is already running. If they arrive first, they wait until a member opens the room.
- **Same look as before.** The welcome page uses the ABC-Zug header image. The `config.js` tweaks of the old Ansible role are carried over: deep linking disabled, prejoin page without the "no audio"/"by phone" buttons, noise and no-audio detection.
- **Own TURN server.** coturn provides STUN/TURN on 3478 and TURNS on 5349, as before.
- **Let's Encrypt.** Certificates come from NixOS' ACME module.

It replaces `ansible_role_jitsi/` (Ubuntu 20, Prosody 0.12, a password-grant OAuth module). Everything is on current versions from `nixos-unstable`: Jitsi Meet 1.0.9365, Prosody 13, and the Nordeck Keycloak adapter v20261116.

## How login works

1. A visitor opens `https://<host>/<room>`. nginx first sends them through a silent Keycloak check (`prompt=none`).
   - Anyone already signed in to Keycloak comes back with a Jitsi token (JWT) for that room and is a member.
   - Everyone else comes back as a guest and connects anonymously via `guest.<host>`.
2. Jicofo only creates a conference for users authenticated on the main domain. A guest who arrives at an empty room sees "Waiting for the host…". Their **"I am the host" / "Log in"** button opens the normal Keycloak login.
3. Once a member is in the room, waiting guests are let in automatically.

The service `jitsi-keycloak-adapter` (from [nordeck/jitsi-keycloak-adapter](https://github.com/nordeck/jitsi-keycloak-adapter)) handles the OIDC authorization-code flow and signs the JWT. Prosody verifies the JWT with the shared secret.

## Using it on a NixOS host

In the host's `flake.nix`:

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    abc-zug-jitsi = {
      url = "git+https://<where-this-repo-lives>";   # or path:/… while testing
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { nixpkgs, abc-zug-jitsi, ... }: {
    nixosConfigurations.myhost = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        ./configuration.nix
        abc-zug-jitsi.nixosModules.default
        {
          services.abc-zug-jitsi = {
            enable = true;
            hostName = "meet.example.org";
            keycloak = {
              url = "https://sso.example.org";      # Keycloak origin, no path
              realm = "abc-zug";
              clientId = "jitsi";
              clientSecretFile = "/run/secrets/jitsi-oidc-client-secret"; # null for a public client
            };
            jwt.secretFile = "/run/secrets/jitsi-jwt-secret";
            turn.secretFile = "/run/secrets/jitsi-turn-secret";
          };

          # Let's Encrypt (replaces the role's jitsi_letsencrypt_email)
          security.acme = {
            acceptTerms = true;
            defaults.email = "letsencrypt@example.org";
          };

          # Required, see "Insecure package" below. Use the version from the error message.
          nixpkgs.config.permittedInsecurePackages = [ "jitsi-meet-1.0.9365" ];
        }
      ];
    };
  };
}
```

### Secrets

Every secret is a **path to a file on the host**. Paths are given as strings, so the secrets never land in the world-readable Nix store. The files work with agenix or sops-nix, or you can create them by hand:

```sh
install -d -m 700 /run/secrets       # or wherever your secret manager puts them
openssl rand -hex 32 > /run/secrets/jitsi-jwt-secret     # new; shared by the adapter and Prosody
openssl rand -hex 32 > /run/secrets/jitsi-turn-secret    # may reuse vault_jitsi_static_auth_secret
printf '%s' '<client secret from Keycloak>' > /run/secrets/jitsi-oidc-client-secret
chmod 600 /run/secrets/jitsi-*
```

Root-owned with mode 600 is fine. The services get the files through systemd `LoadCredential`.

### Keycloak client

In the realm, create or adjust the OpenID Connect client (`clientId`):

| Setting | Value |
|---|---|
| Client authentication | On (confidential, set `clientSecretFile`) or off (public, `clientSecretFile = null`) |
| Authentication flow | **Standard flow** only. The old password grant ("Direct access grants") is no longer needed and can be switched off. |
| Valid redirect URIs | `https://meet.example.org/static/oidc-adapter.html*` |
| Web origins | `https://meet.example.org` |

The adapter reads `name`, `preferred_username`, and `email` from the userinfo endpoint to show the member's name in the meeting.

### DNS and network

- An A/AAAA record for `hostName` pointing to the host. No other records are needed (the `guest.`/`auth.` names are internal to Prosody).
- Ports opened by the module (`openFirewall = true`): TCP 80, 443, 4443, 3478, and 5349; UDP 10000 and 3478, plus the TURN relay range 49152–65535 (`turn.minPort`/`turn.maxPort`).
- **Behind NAT** (e.g. a cloud VM with a private IP): set `services.jitsi-videobridge.nat.localAddress` and `services.jitsi-videobridge.nat.publicAddress`. Add the private address to `services.abc-zug-jitsi.turn.allowedPeerIps`, because coturn refuses to relay to private ranges by default.

### Insecure package / first build

nixpkgs marks Jitsi Meet as insecure because the web app bundles **libolm**, which is used only for the optional end-to-end encryption feature. The host must allow it explicitly: either `permittedInsecurePackages` with the exact version (above), or by name with `nixpkgs.config.allowInsecurePredicate = pkg: lib.getName pkg == "jitsi-meet";`. Use the by-name form for hosts that update automatically, so a new Jitsi version doesn't stop the update. Without either, evaluation stops with a message naming the exact version.

Because of the insecure flag, cache.nixos.org has no binary for `jitsi-meet`. The **first deployment builds the web app from source**, an npm build that takes several minutes and needs a few GB of RAM. Later deployments reuse it until nixpkgs updates Jitsi.

## Deploying the meet host

The flake also contains the production machine, `nixosConfigurations.meet`: the Jitsi server at `meet.abc-zug.info`.

| File | Contents |
|---|---|
| `hosts/meet/configuration.nix` | the host's own config (GRUB, NetworkManager, SSH, ...), from `nixos-generate-config` |
| `hosts/meet/hardware-configuration.nix` | generated, unchanged |
| `hosts/meet/jitsi.nix` | this module, Let's Encrypt, Keycloak `https://kc.abc-zug.info/realms/abc-zug`, secrets |
| `secrets/meet.yaml` | sops-encrypted secrets: `jwt_secret`, `turn_secret`, `keycloak_client_secret` |
| `.sops.yaml` | who can decrypt them |

### 1. Host key for the secrets

At activation, sops-nix decrypts `secrets/meet.yaml` with the host's SSH host key (`/etc/ssh/ssh_host_ed25519_key`). The file is encrypted for that key and for the admin SSH key (`~/.ssh/id_ed25519`). If the host is reinstalled, its host key changes. Then update the `&meet` entry in `.sops.yaml` and re-encrypt:

```sh
ssh-keyscan -t ed25519 meet.abc-zug.info | nix run nixpkgs#ssh-to-age   # -> new age1... for "&meet"
SOPS_AGE_SSH_PRIVATE_KEY_FILE=~/.ssh/id_ed25519 nix run nixpkgs#sops -- updatekeys secrets/meet.yaml
```

### 2. Keycloak client secret (once)

Keycloak generates the client secret:

1. In realm `abc-zug`, create the OpenID Connect client `jitsi` as described under [Keycloak client](#keycloak-client): client authentication on, standard flow only, redirect URI `https://meet.abc-zug.info/static/oidc-adapter.html*`.
2. Copy the secret from **Clients → jitsi → Credentials**.
3. Put it into the secrets file in place of the placeholder `CHANGEME`:

   ```sh
   SOPS_AGE_SSH_PRIVATE_KEY_FILE=~/.ssh/id_ed25519 nix run nixpkgs#sops -- secrets/meet.yaml
   ```

Until then, everything runs except member login.

`jwt_secret` and `turn_secret` were generated randomly. To keep the old TURN secret from the Ansible vault, put it in `turn_secret` the same way.

### 3. Deploy

Commit the changes first: a git flake only sees tracked files. Then build on the host itself, because macOS cannot build x86_64-linux:

```sh
nixos-rebuild switch --flake .#meet \
  --target-host root@meet.abc-zug.info --build-host root@meet.abc-zug.info
```

(Without `nixos-rebuild` on the Mac: `nix run nixpkgs#nixos-rebuild -- switch ...`.) The first build compiles Jitsi Meet from source and takes a while.

Before the first deploy, make sure:
- DNS for `meet.abc-zug.info` points at the machine, so Let's Encrypt can issue the certificate.
- The ports from [DNS and network](#dns-and-network) are reachable. Behind NAT, also set `services.jitsi-videobridge.nat.*` and `services.abc-zug-jitsi.turn.allowedPeerIps`.

Afterwards, check:
- `systemctl status prosody jicofo jitsi-videobridge2 coturn jitsi-keycloak-adapter`
- Open a room as a member and as a guest. A guest alone sees "Waiting for the host"; once a member is in, the guest gets in.

### Automatic updates

`hosts/meet/auto-upgrade.nix` sets up NixOS' `system.autoUpgrade`:

- **Schedule:** every night at 03:30 (plus a random delay of up to 30 min).
- **What it does:** the server rebuilds itself from the copy of this flake that the last deploy put on it, with `nixpkgs` and `sops-nix` moved to their latest revisions. It needs no git remote. A new Jitsi version is compiled on the server, which can take a while.
- **Reboots:** only if the kernel, initrd or kernel modules changed, and only between 03:00 and 06:00. A meeting running at that time is cut off. If a build finishes after 06:00, the reboot waits for the next night.
- **Clean-up:** after each successful update, and weekly, garbage collection removes system generations older than 14 days, and the Nix store is optimised.

**Important:** the updated lock file stays on the server. Before every manual deploy, run `nix flake update` locally and commit `flake.lock`. Otherwise the deploy rolls the server back to the older nixpkgs pinned in the repo.

Your own changes (to the module, host config or secrets) only reach the server through a manual deploy. After that, the nightly update starts from the new copy.

Check the updates with:
- `systemctl list-timers nixos-upgrade`
- `journalctl -u nixos-upgrade -b`

To run one now: `systemctl start nixos-upgrade`.

### Hardening

`hosts/meet/hardening.nix` (host) and the module (any host) add:

- **SSH:** keys only, root only, no forwarding, 3 auth attempts. OpenSSH's built-in per-source penalties replace fail2ban.
- **Accounts:** declarative users (`mutableUsers = false`), no sudo. Only root may use Nix.
- **Network:** nftables firewall. Only the Jitsi, TURN and SSH ports are open; the unused videobridge TCP port 4443 is closed. The kernel ignores ICMP redirects and source routing.
- **Kernel:** no kexec or hibernation, restricted kernel pointers, ptrace and BPF JIT. Rarely used protocols and file systems are blacklisted.
- **Core dumps:** not stored, because they would contain the service secrets.
- **Services:** Prosody runs with a read-only system, no capabilities beyond binding ports, and a syscall filter. The Keycloak adapter and coturn were already sandboxed.
- **Web:**
  - HSTS, `nosniff` and `Referrer-Policy: same-origin`.
  - No `X-Frame-Options`, so other websites can embed Jitsi (iframe / External API).
  - Jitsi makes no third-party requests (gravatar etc.).

Deliberately not used:
- the nixpkgs `hardened` profile, which breaks Java and V8;
- fail2ban, because of the lockout risk with a locked root password;
- locking kernel modules, because nftables loads them late.

## Options

All options are under `services.abc-zug-jitsi`:

| Option | Default | Purpose |
|---|---|---|
| `hostName` | – | public FQDN |
| `keycloak.url` / `.realm` / `.clientId` / `.clientSecretFile` | – / – / `"jitsi"` / `null` | OIDC client |
| `keycloak.internalUrl` | `null` | Keycloak origin for server-to-server calls, if different |
| `keycloak.adapterPort` | `9000` | local port of the adapter |
| `jwt.secretFile` | – | HS256 secret |
| `jwt.appId` | `"abc-zug-jitsi"` | token issuer/audience |
| `jwt.lifetime` | `3600` | token lifetime in seconds |
| `turn.enable` / `.secretFile` | `true` / – | coturn |
| `turn.minPort` / `.maxPort` / `.allowedPeerIps` | `49152` / `65535` / `[]` | relay settings |
| `welcomeBackground` | `assets/welcome-background.png` | welcome page header image |
| `openFirewall` | `true` | open the ports listed above |

Anything else can be adjusted through the upstream options the module builds on:
- `services.jitsi-meet.config` and `services.jitsi-meet.interfaceConfig` (merged into `config.js`/`interface_config.js`)
- `services.jitsi-videobridge.*`, `services.jicofo.config`, `services.prosody.*`

## What changed compared to the Ansible role

| Ansible role | This flake |
|---|---|
| apt repositories, `jitsi-meet` from download.jitsi.org | nixpkgs `nixos-unstable` (`services.jitsi-meet`) |
| `mod_auth_oauth`: password grant against Keycloak, typed into Jitsi's login dialog | Keycloak login page (authorization-code flow), the adapter issues a JWT, Prosody `token` auth |
| Guests on the unused name `guest.jitsi-meet.example.com` | `guest.<hostName>` |
| Full copy of the 2023 `all.css` | dropped. It only differed from stock in its background image, and a 2023 copy would break the current UI. The image is kept. |
| `install-letsencrypt-cert.sh` | NixOS ACME, renewals restart nginx and coturn |
| `prosodyctl register focus …` with a vault password | handled by the upstream module (generated secrets in `/var/lib/jitsi-meet`) |
| firewalld incl. SSH | NixOS firewall. SSH stays the host's business. |
| LDAP/saslauthd variant | not carried over |

## Development

```sh
nix flake check                        # evaluates everything; the VM test needs a Linux builder
nix build .#checks.x86_64-linux.vm     # NixOS VM smoke test (Linux, KVM)
nix build .#jitsi-keycloak-adapter     # also builds on macOS
```

The VM test runs without Keycloak, ACME, or TURN. It checks:
- all services start, with token auth on the main host and anonymous auth on `guest.`
- jicofo requires authentication
- room URLs go through the silent-SSO redirect, and the adapter redirects to Keycloak
- `config.js` contains the ported settings
- the custom background is served

The full login → room → guest-joins flow has to be checked by hand against the real Keycloak.

### Updating

- **Jitsi, Prosody, coturn:** `nix flake update` (follows nixos-unstable). If the host allows Jitsi with a versioned `permittedInsecurePackages`, update that version too. (`meet` allows it by name, see below.)
- **Keycloak adapter:** bump `version` and `hash` in `pkgs/jitsi-keycloak-adapter.nix`. Its `jsr:` dependencies are pinned file by file there (see the comment at the top). The build fails loudly if upstream changed its imports.
