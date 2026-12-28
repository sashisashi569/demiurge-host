{ config, lib, pkgs, ... }:

let
  layout = import ../../lib/zfs-layout.nix;

  datasetCommands = lib.concatStringsSep "\n" (
    lib.mapAttrsToList
      (name: cfg:
        let
          qname = lib.escapeShellArg name;
          qmount = lib.escapeShellArg cfg.mountpoint;
          propertyCommands = lib.concatStringsSep "\n" (
            lib.mapAttrsToList
              (property: value: "${pkgs.zfs}/bin/zfs set ${property}=${lib.escapeShellArg value} ${qname}")
              cfg.properties
          );
        in
        ''
          if ! ${pkgs.zfs}/bin/zfs list -H -o name ${qname} >/dev/null 2>&1; then
            ${pkgs.zfs}/bin/zfs create -p -o mountpoint=${qmount} ${qname}
          else
            current_mountpoint="$(${pkgs.zfs}/bin/zfs get -H -o value mountpoint ${qname})"
            if [ "$current_mountpoint" != ${qmount} ]; then
              ${pkgs.zfs}/bin/zfs set mountpoint=${qmount} ${qname}
            fi
          fi
          ${propertyCommands}
        ''
      )
      layout.datasets
  );
in
{
  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.extraPools = [ "appdata" "storage" ];
  boot.zfs.forceImportRoot = false;
  boot.kernelModules = [ "zfs" ];
  boot.extraModprobeConfig = "options zfs zfs_arc_max=8589934592";

  networking.hostId = "4f3a9c21";

  services.zfs.autoScrub = {
    enable = true;
    pools = [ "appdata" "storage" ];
    interval = "monthly";
  };

  systemd.services.zfs-dataset-init = {
    description = "Create and configure ZFS datasets";
    wantedBy = [ "multi-user.target" ];
    after = [ "zfs-import.target" "zfs-mount.service" ];
    before = [ "multi-user.target" ];
    path = [ pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -eu
      ${datasetCommands}
      for dataset in appdata/microvms storage/nextcloud storage/immich storage/open-webui; do
        if [ "$(${pkgs.zfs}/bin/zfs get -H -o value mounted "$dataset")" != "yes" ]; then
          ${pkgs.zfs}/bin/zfs mount "$dataset" || true
        fi
      done
      install -d -o 33 -g 33 -m 0750 /srv/storage/nextcloud/data
      install -d -o 999 -g 999 -m 0750 /srv/storage/immich
      install -d -o 1000 -g 1000 -m 0750 /srv/storage/open-webui/workspace
    '';
  };
}
