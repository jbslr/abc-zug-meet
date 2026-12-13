# The Jitsi Meet web app with the ABC-Zug customizations:
#  - our own welcome page header image (the only real change in the old,
#    fully copied all.css of the Ansible role was this image)
#  - the static OIDC pages of the Keycloak adapter (static/oidc-*.html)
#
# Built as a tree of symlinks into the stock package rather than via
# overrideAttrs. That way the (large, not binary-cached) jitsi-meet build is
# shared with what services.jitsi-meet uses for config.js.
{
  runCommand,
  jitsi-meet,
  jitsi-keycloak-adapter,
  welcomeBackground ? ../assets/welcome-background.png,
}:

runCommand "jitsi-meet-branded-${jitsi-meet.version}"
  {
    inherit (jitsi-meet) version;
    passthru.unbranded = jitsi-meet;
  }
  ''
    mkdir -p $out
    cp -rs --no-preserve=mode ${jitsi-meet}/. $out/

    rm $out/images/welcome-background.png
    cp ${welcomeBackground} $out/images/welcome-background.png

    for f in ${jitsi-keycloak-adapter}/share/jitsi-keycloak-adapter/static/*; do
      rm -f "$out/static/$(basename "$f")"
      cp "$f" $out/static/
    done
  ''
