{ config, lib, pkgs, inputs, ... }:

let
  vmNames = [ "nextcloud" "immich" "open-webui" "open-terminal" ];
in
{
  microvm = {
    autostart = lib.mkForce vmNames;

    vms = {
      nextcloud = {
        autostart = true;
        specialArgs = { inherit inputs; };
        config = {
          imports = [ ../vms/nextcloud.nix ];
        };
      };
      immich = {
        autostart = true;
        specialArgs = { inherit inputs; };
        config = {
          imports = [ ../vms/immich.nix ];
        };
      };
      open-webui = {
        autostart = true;
        specialArgs = { inherit inputs; };
        config = {
          imports = [ ../vms/open-webui.nix ];
        };
      };
      open-terminal = {
        autostart = true;
        specialArgs = { inherit inputs; };
        config = {
          imports = [ ../vms/open-terminal.nix ];
        };
      };
    };
  };

  systemd.services.microvm-state-dirs = {
    description = "Create per-MicroVM state directories";
    wantedBy = [ "multi-user.target" ];
    after = [ "zfs-dataset-init.service" ];
    before = map (name: "install-microvm-${name}.service") vmNames;
    path = [ pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -eu
      install -d -o microvm -g kvm -m 0775 ${config.microvm.stateDir} \
        ${lib.concatMapStringsSep " " (name: "${config.microvm.stateDir}/${name}") vmNames}
    '';
  };
}
