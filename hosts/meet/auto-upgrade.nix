# Nightly unattended upgrade.
#
# Every deploy ships a copy of this flake into the system closure (`self`).
# The nixos-upgrade timer rebuilds from that copy with nixpkgs and sops-nix
# moved to their latest revisions, so the server needs no git remote. The
# updated lock file is not written anywhere: run `nix flake update` locally
# before the next manual deploy, otherwise that deploy goes back to the
# older nixpkgs pinned in the repo.
{ self, ... }:

{
  system.autoUpgrade = {
    enable = true;
    flake = "${self}#meet";
    upgrade = false; # flakes: no channels to update
    flags = [
      "--update-input"
      "nixpkgs"
      "--update-input"
      "sops-nix"
      "--no-write-lock-file"
      "--print-build-logs"
    ];
    dates = "03:30";
    randomizedDelaySec = "30min";
    # Reboot only if kernel, initrd or modules changed, and only at night.
    # If a long build (e.g. a new Jitsi version compiled from source) finishes
    # after 06:00, the switch waits for the next night.
    allowReboot = true;
    rebootWindow = {
      lower = "03:00";
      upper = "06:00";
    };
    runGarbageCollection = true;
  };

  nix.gc = {
    automatic = true;
    options = "--delete-older-than 14d";
  };
  nix.optimise.automatic = true;
}
