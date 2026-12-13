# Nordeck's Jitsi Keycloak adapter (https://github.com/nordeck/jitsi-keycloak-adapter).
#
# A small Deno service that sends users through Keycloak's OIDC
# authorization-code flow and hands Jitsi a signed JWT for the room.
#
# Its few `jsr:` dependencies are fetched file by file at pinned versions and
# the import specifiers are rewritten to the local copies. The service then
# runs with `--no-remote` and never downloads code at runtime.
#
# Updating: bump `version`/`hash`, then check the `jsr:` imports in adapter.ts
# (`substituteInPlace --replace-fail` fails loudly if they changed) and
# prefetch new dependency files with `nix store prefetch-file https://jsr.io/<path>`.
{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  fetchurl,
  deno,
  makeWrapper,
}:

let
  # path below https://jsr.io/  ->  hash
  jsrFiles = {
    "@std/http/1.1.4/status.ts" = "sha256-y2wH+eJUh/wHaPhEclx3F1Dh5dh/me1J7FTDJKLvMFQ=";
    "@std/encoding/1.0.11/base64.ts" = "sha256-oK8pP1SN8hqk5z4/wMp1fo30br6KfoR5vesmcDpbdxo=";
    "@std/encoding/1.0.11/base64url.ts" = "sha256-J59seTD9jgxjS/K+tf5PvQuKV3jwzRxciDL4bitGaI4=";
    "@std/encoding/1.0.11/_common64.ts" = "sha256-Y+A2hdJT6llVfyADRykB02JivgU27p1j23zZ+srM0QY=";
    "@std/encoding/1.0.11/_common_detach.ts" = "sha256-cc5seELo2BUaiqFTNSpm/9UShjvR0wnksyo9RcZ9XuM=";
    "@std/encoding/1.0.11/_types.ts" = "sha256-IvUbHHPKVtgkNTaVlVnAcP9umedtmEalWlHs+Hh0Zfw=";
    "@emrahcom/jwt/0.4.10/mod.ts" = "sha256-UV8GTD0LQHxw9YpZ/xKBoFr0dwb0n57p4QsefYeWav4=";
    "@emrahcom/jwt/0.4.10/algorithm.ts" = "sha256-GEIYh4sM4Sank206G8S2ZVWCLJv4Wj9pPDE0zlvL/UE=";
    "@emrahcom/jwt/0.4.10/signature.ts" = "sha256-TQdZ5/37xE+rRjbHdh8aRTaqWpnVlO3inOEYenl72ls=";
    "@emrahcom/jwt/0.4.10/util.ts" = "sha256-XLJk0hJcVTZ44RRGvPoElAJdEg4/WdCjqzj2gA3vaX0=";
  };

  copyJsrFiles = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (path: hash: ''
      install -Dm644 ${
        fetchurl {
          url = "https://jsr.io/${path}";
          inherit hash;
        }
      } vendor/${path}
    '') jsrFiles
  );
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "jitsi-keycloak-adapter";
  version = "20261116";

  src = fetchFromGitHub {
    owner = "nordeck";
    repo = "jitsi-keycloak-adapter";
    tag = "v${finalAttrs.version}";
    hash = "sha256-k7g6zY1GXBw4zdsrr/UWSW4INXmdZGnxW0rXw9gQ2PU=";
  };

  nativeBuildInputs = [
    deno
    makeWrapper
  ];

  postPatch = ''
    ${copyJsrFiles}

    substituteInPlace adapter.ts \
      --replace-fail '"jsr:@std/http@^1.0.23/status"' '"./vendor/@std/http/1.1.4/status.ts"' \
      --replace-fail '"jsr:@std/encoding@^1.0.10/base64"' '"./vendor/@std/encoding/1.0.11/base64.ts"' \
      --replace-fail '"jsr:@emrahcom/jwt@^0.4.8"' '"./vendor/@emrahcom/jwt/0.4.10/mod.ts"' \
      --replace-fail '"jsr:@emrahcom/jwt@^0.4.8/algorithm"' '"./vendor/@emrahcom/jwt/0.4.10/algorithm.ts"'

    for f in vendor/@emrahcom/jwt/0.4.10/{mod,signature}.ts; do
      substituteInPlace "$f" \
        --replace-fail '"jsr:/@std/encoding@^1.0.10/base64url"' '"../../../@std/encoding/1.0.11/base64url.ts"'
    done
  '';

  dontBuild = true;

  # Type-check offline: fails if any import is still unresolved or remote.
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    DENO_DIR="$TMPDIR/deno" deno check --no-remote --no-lock --no-config adapter.ts
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall

    share=$out/share/jitsi-keycloak-adapter
    mkdir -p $share
    cp -r adapter.ts config.ts context.ts vendor $share/
    cp -r templates/usr/share/jitsi-meet/static $share/static

    makeWrapper ${lib.getExe deno} $out/bin/jitsi-keycloak-adapter \
      --add-flags "run --no-remote --no-lock --no-config --no-prompt --allow-net --allow-env $share/adapter.ts"

    runHook postInstall
  '';

  meta = {
    description = "Keycloak (OIDC) to JWT adapter for Jitsi Meet";
    homepage = "https://github.com/nordeck/jitsi-keycloak-adapter";
    license = lib.licenses.asl20;
    mainProgram = "jitsi-keycloak-adapter";
    platforms = deno.meta.platforms;
  };
})
