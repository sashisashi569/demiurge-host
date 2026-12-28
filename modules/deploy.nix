{ config, lib, pkgs, ... }:

let
  cfg = config.demiurge.deploy;

  deployScript = pkgs.writeShellScript "nixos-deploy" ''
    set -euo pipefail
    export PATH=/run/current-system/sw/bin:${lib.makeBinPath [
      pkgs.git
      pkgs.zfs
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.gnused
      pkgs.findutils
      pkgs.util-linux
    ]}

    repo=${lib.escapeShellArg cfg.repository}
    checkout=${lib.escapeShellArg cfg.checkoutDirectory}
    host=${lib.escapeShellArg cfg.hostName}
    marker=/var/lib/nixos-deploy/last-success
    snapshot_dataset=${lib.escapeShellArg cfg.snapshotDataset}

    mkdir -p "$checkout"
    if [ ! -d "$checkout/.git" ]; then
      git -C "$checkout" init -q
      git -C "$checkout" remote add origin "$repo"
    elif git -C "$checkout" remote get-url origin >/dev/null 2>&1; then
      git -C "$checkout" remote set-url origin "$repo"
    else
      git -C "$checkout" remote add origin "$repo"
    fi

    cd "$checkout"
    git fetch --prune origin master
    new="$(git rev-parse origin/master)"

    if [ -f "$marker" ] && [ "$(cat "$marker")" = "$new" ]; then
      exit 0
    fi

    mkdir -p "$(dirname "$marker")"
    prev_system="$(readlink -f /nix/var/nix/profiles/system)"
    git reset --hard "$new"

    if zfs list -H -o name "$snapshot_dataset" >/dev/null 2>&1; then
      zfs snapshot "$snapshot_dataset@pre-deploy-$(date +%Y%m%d-%H%M%S)" || true
    fi

    set +e
    nixos-rebuild switch --flake ".#$host"
    rc=$?
    set -e

    if [ "$rc" -eq 0 ]; then
      printf '%s\n' "$new" > "$marker"
      new_kernel="$(readlink -f /run/current-system/kernel || true)"
      booted_kernel="$(readlink -f /run/booted-system/kernel || true)"
      new_initrd="$(readlink -f /run/current-system/initrd 2>/dev/null || true)"
      booted_initrd="$(readlink -f /run/booted-system/initrd 2>/dev/null || true)"
      if [ "$new_kernel" != "$booted_kernel" ] || \
         { [ -n "$new_initrd" ] && [ -n "$booted_initrd" ] && [ "$new_initrd" != "$booted_initrd" ]; }; then
        echo "deploy complete: reboot-required (kernel or initrd changed)"
      else
        echo "deploy complete"
      fi
    else
      if [ "$(readlink -f /nix/var/nix/profiles/system)" != "$prev_system" ]; then
        nixos-rebuild switch --rollback || true
      fi
      echo "deploy failed: rolled back to previous generation" >&2
      exit "$rc"
    fi
  '';

  pruneScript = pkgs.writeShellScript "nixos-deploy-prune" ''
    set -euo pipefail
    export PATH=/run/current-system/sw/bin:${lib.makeBinPath [
      pkgs.zfs
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.gawk
    ]}

    dataset=${lib.escapeShellArg cfg.snapshotDataset}
    days=${toString cfg.snapshotRetentionDays}
    cutoff=$(( $(date +%s) - days * 86400 ))

    if ! zfs list -H -o name "$dataset" >/dev/null 2>&1; then
      exit 0
    fi

    snapshots="$(zfs list -H -o name -t snapshot "$dataset" | grep '@pre-deploy-' || true)"
    [ -n "$snapshots" ] || exit 0

    while IFS= read -r snapshot; do
      created="$(zfs get -H -o value creation "$snapshot")"
      created_epoch="$(date -d "$created" +%s)"
      if [ "$created_epoch" -lt "$cutoff" ]; then
        zfs destroy "$snapshot"
      fi
    done <<< "$snapshots"
  '';
in
{
  options.demiurge.deploy = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable scheduled deployment from the configuration repository.";
    };
    repository = lib.mkOption {
      type = lib.types.str;
      default = "https://github.com/sashisashi569/demiurge-host.git";
      description = "Git URL of the configuration repository to deploy from.";
    };
    checkoutDirectory = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/nixos-config";
      description = "Local working tree used to check out the configuration repository.";
    };
    hostName = lib.mkOption {
      type = lib.types.str;
      default = config.networking.hostName;
      description = "NixOS configuration attribute name (flake .#<host>).";
    };
    snapshotDataset = lib.mkOption {
      type = lib.types.str;
      default = "appdata/microvms";
      description = "ZFS dataset snapshotted before every deploy.";
    };
    snapshotRetentionDays = lib.mkOption {
      type = lib.types.ints.positive;
      default = 14;
      description = "Number of days to keep pre-deploy snapshots.";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services.nixos-deploy = {
      description = "Deploy NixOS configuration from GitHub master";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        Type = "oneshot";
        User = "root";
        StandardOutput = "journal";
        StandardError = "journal";
        ExecStart = deployScript;
      };
    };

    systemd.timers.nixos-deploy = {
      description = "Scheduled NixOS deployment";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "Tue,Sat *-*-* 04:00:00";
        Persistent = true;
        Unit = "nixos-deploy.service";
      };
    };

    systemd.services.nixos-deploy-prune = {
      description = "Prune old pre-deploy ZFS snapshots";
      serviceConfig = {
        Type = "oneshot";
        User = "root";
        ExecStart = pruneScript;
      };
    };

    systemd.timers.nixos-deploy-prune = {
      description = "Weekly pre-deploy snapshot cleanup";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "Sun *-*-* 04:30:00";
        Persistent = true;
        Unit = "nixos-deploy-prune.service";
      };
    };
  };
}
