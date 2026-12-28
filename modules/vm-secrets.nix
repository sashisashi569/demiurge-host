{ config, lib, pkgs, ... }:

let
  vmNames = [ "nextcloud" "immich" "open-webui" "open-terminal" ];

  # Host-side secret inputs materialized into /run/vm-secrets/<vm>.
  # Keep this in sync with the install commands in prepare.
  vmSecretInputs = {
    nextcloud = {
      secrets = [
        "nextcloud_db_password"
        "nextcloud_admin_password"
        "tailscale_authkey"
      ];
      templates = [ ];
    };
    immich = {
      secrets = [
        "immich_db_password"
        "tailscale_authkey"
      ];
      templates = [ ];
    };
    open-webui = {
      secrets = [
        "open_webui_secret_key"
        "open_webui_admin_password"
        "open_terminal_api_key"
        "tailscale_authkey"
      ];
      templates = [ "open-webui-env" ];
    };
    open-terminal = {
      secrets = [ "open_terminal_api_key" ];
      templates = [ "open-terminal-env" ];
    };
  };

  triggersFor = vm:
    let inputs = vmSecretInputs.${vm};
    in
    lib.unique (
      map (secret: config.sops.secrets.${secret}.sopsFileHash) inputs.secrets
      ++ map (template: toString config.sops.templates.${template}.file) inputs.templates
    );

  allTriggers = lib.unique (lib.concatMap triggersFor vmNames);

  prepare = pkgs.writeShellScript "vm-secrets-prepare" ''
    set -euo pipefail
    umask 077

    install -d -m 0750 -o root -g root /run/vm-secrets
    for vm in ${lib.concatStringsSep " " vmNames}; do
      install -d -m 0750 -o root -g root "/run/vm-secrets/$vm"
    done

    install -m 0400 -o root -g root /run/secrets/nextcloud_db_password /run/vm-secrets/nextcloud/db_password
    install -m 0400 -o root -g root /run/secrets/nextcloud_admin_password /run/vm-secrets/nextcloud/admin_password
    install -m 0400 -o root -g root /run/secrets/tailscale_authkey /run/vm-secrets/nextcloud/tailscale_authkey

    install -m 0400 -o root -g root /run/secrets/immich_db_password /run/vm-secrets/immich/db_password
    install -m 0400 -o root -g root /run/secrets/tailscale_authkey /run/vm-secrets/immich/tailscale_authkey

    install -m 0400 -o root -g root /run/secrets/rendered/open-webui-env /run/vm-secrets/open-webui/webui-env
    install -m 0400 -o root -g root /run/secrets/tailscale_authkey /run/vm-secrets/open-webui/tailscale_authkey
    rm -f /run/vm-secrets/open-webui/open-terminal-env

    install -m 0400 -o root -g root /run/secrets/rendered/open-terminal-env /run/vm-secrets/open-terminal/open-terminal-env
  '';
in
{
  systemd.services =
    lib.listToAttrs (map (vm: {
      name = "microvm@${vm}";
      value.restartTriggers = triggersFor vm;
    }) vmNames)
    // {
      vm-secrets-prepare = {
        description = "Materialize per-MicroVM secret shares";
        wantedBy = [ "multi-user.target" ];
        after = [ "sops-install-secrets.service" ];
        requires = [ "sops-install-secrets.service" ];
        before =
          map (vm: "microvm@${vm}.service") vmNames
          ++ map (vm: "microvm-virtiofsd@${vm}.service") vmNames;
        restartTriggers = allTriggers;
        path = [ pkgs.coreutils ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          User = "root";
          ExecStart = prepare;
        };
      };
    };
}
