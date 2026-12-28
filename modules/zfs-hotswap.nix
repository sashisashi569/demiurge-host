{ config, lib, pkgs, disks, ... }:

let
  poolInvocations = lib.concatStringsSep "\n" (
    lib.mapAttrsToList
      (pool: cfg:
        "sync_pool ${lib.escapeShellArg pool} ${
          lib.concatMapStringsSep " " (device: lib.escapeShellArg device) cfg.devices
        }")
      disks
  );
in
{
  systemd.services.zfs-device-sync = {
    description = "Reconcile configured ZFS devices and replace failed disks";
    wantedBy = [ "multi-user.target" ];
    after = [ "zfs-import.target" "zfs-mount.service" ];
    restartTriggers = [ (builtins.toJSON disks) ];
    path = with pkgs; [
      zfs
      util-linux
      coreutils
      gnugrep
      gnused
      gawk
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -eu

      sync_pool() {
        pool="$1"
        shift
        expected=("$@")

        if ! zpool list -H -o name "$pool" >/dev/null 2>&1; then
          echo "zfs-device-sync: pool $pool is not imported" >&2
          return 1
        fi

        status="$(zpool status -P "$pool")"

        if printf '%s\n' "$status" | grep -q 'resilver in progress'; then
          echo "zfs-device-sync: $pool is resilvering; skipping"
          return 0
        fi

        present=()
        missing=()
        missing_norm=()
        while IFS= read -r line; do
          first="$(awk '{print $1}' <<<"$line")"
          state="$(awk '{print $2}' <<<"$line")"
          case "$first" in
            /dev/disk/by-id/*)
              norm="''${first%-part1}"
              case "$state" in
                UNAVAIL|FAULTED|REMOVED)
                  missing+=("$first")
                  missing_norm+=("$norm")
                  ;;
                *)
                  present+=("$norm")
                  ;;
              esac
              ;;
          esac
        done < <(printf '%s\n' "$status" | awk '$1 ~ /^\/dev\/disk\/by-id\// { print $0 }')

        while IFS= read -r device; do
          if [ -n "$device" ]; then
            norm="''${device%-part1}"
            duplicate=0
            for ((i = 0; i < ''${#missing_norm[@]}; i++)); do
              [ "''${missing_norm[$i]}" = "$norm" ] && duplicate=1
            done
            if [ "$duplicate" -eq 0 ]; then
              missing+=("$device")
              missing_norm+=("$norm")
            fi
          fi
        done < <(printf '%s\n' "$status" | grep -E 'UNAVAIL|FAULTED|REMOVED' | sed -n 's/.* was \([^ ]*\).*/\1/p')

        if printf '%s\n' "$status" | grep -qE 'UNAVAIL|FAULTED|REMOVED' && [ "''${#missing[@]}" -eq 0 ]; then
          echo "zfs-device-sync: $pool has a faulted device without a recoverable path; manual intervention required" >&2
          return 1
        fi

        if [ "''${#missing[@]}" -eq 0 ]; then
          echo "zfs-device-sync: $pool has all configured devices"
          return 0
        fi

        if [ "''${#missing[@]}" -ne 1 ]; then
          echo "zfs-device-sync: $pool has multiple missing devices; refusing automatic replacement" >&2
          return 1
        fi

        candidate=""
        for device in "''${expected[@]}"; do
          found=0
          for current in "''${present[@]}"; do
            [ "$current" = "$device" ] && found=1
          done
          for current in "''${missing_norm[@]}"; do
            [ "$current" = "$device" ] && found=1
          done
          if [ "$found" -eq 0 ]; then
            if [ -n "$candidate" ]; then
              echo "zfs-device-sync: $pool has multiple replacement candidates: $candidate and $device" >&2
              return 1
            fi
            candidate="$device"
          fi
        done

        if [ -z "$candidate" ]; then
          echo "zfs-device-sync: no replacement candidate configured for $pool" >&2
          return 1
        fi

        if [ ! -b "$candidate" ]; then
          echo "zfs-device-sync: replacement $candidate is not a block device" >&2
          return 1
        fi

        if zdb -l "$candidate" >/dev/null 2>&1; then
          echo "zfs-device-sync: replacement $candidate has a ZFS label; refusing automatic replacement" >&2
          return 1
        fi

        if [ -n "$(wipefs -n "$candidate")" ]; then
          echo "zfs-device-sync: replacement $candidate has existing signatures; refusing automatic replacement" >&2
          return 1
        fi

        old_device="''${missing[0]}"
        echo "zfs-device-sync: replacing $old_device with $candidate in $pool"
        wipefs -a "$candidate" >/dev/null
        zpool replace -f "$pool" "$old_device" "$candidate"
      }

      ${poolInvocations}
    '';
  };
}
