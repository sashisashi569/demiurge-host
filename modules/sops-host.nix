{ config, lib, ... }:

{
  sops.age = {
    keyFile = "/var/lib/sops-nix/key.txt";
    generateKey = true;
  };
  sops.useSystemdActivation = true;
  sops.keepGenerations = 0;
  sops.defaultSopsFile = ../secrets/host.yaml;

  sops.secrets = {
    ntfy_topic = {
      sopsFile = ../secrets/host.yaml;
      key = "ntfy_topic";
      mode = "0400";
      owner = "root";
    };
    nextcloud_db_password = {
      sopsFile = ../secrets/nextcloud.yaml;
      key = "nextcloud_db_password";
      mode = "0400";
      owner = "root";
    };
    nextcloud_admin_password = {
      sopsFile = ../secrets/nextcloud.yaml;
      key = "nextcloud_admin_password";
      mode = "0400";
      owner = "root";
    };
    immich_db_password = {
      sopsFile = ../secrets/services.yaml;
      key = "immich_db_password";
      mode = "0400";
      owner = "root";
    };
    tailscale_authkey = {
      sopsFile = ../secrets/services.yaml;
      key = "tailscale_authkey";
      mode = "0400";
      owner = "root";
    };
    open_webui_secret_key = {
      sopsFile = ../secrets/open-webui.yaml;
      key = "open_webui_secret_key";
      mode = "0400";
      owner = "root";
    };
    open_webui_admin_password = {
      sopsFile = ../secrets/open-webui.yaml;
      key = "open_webui_admin_password";
      mode = "0400";
      owner = "root";
    };
    open_terminal_api_key = {
      sopsFile = ../secrets/open-webui.yaml;
      key = "open_terminal_api_key";
      mode = "0400";
      owner = "root";
    };
  };

  sops.templates = {
    "open-webui-env" = {
      mode = "0400";
      owner = "root";
      content = ''
        WEBUI_SECRET_KEY=${config.sops.placeholder.open_webui_secret_key}
        WEBUI_ADMIN_EMAIL=admin@demiurge.local
        WEBUI_ADMIN_PASSWORD=${config.sops.placeholder.open_webui_admin_password}
        MACHINE_CONNECTIONS='[{"id":"open-terminal","name":"VM Open Terminal","url":"http://10.78.0.2:8000","path":"/openapi.json","key":"${config.sops.placeholder.open_terminal_api_key}","auth_type":"bearer","enabled":true,"config":{"access_grants":[{"principal_type":"user","principal_id":"*","permission":"read"}]}}]'
      '';
    };
    "open-terminal-env" = {
      mode = "0400";
      owner = "root";
      content = ''
        OPEN_TERMINAL_API_KEY=${config.sops.placeholder.open_terminal_api_key}
      '';
    };
  };

  systemd.services."microvm@" = {
    after = [ "sops-install-secrets.service" "vm-secrets-prepare.service" ];
    requires = [ "sops-install-secrets.service" "vm-secrets-prepare.service" ];
  };
  systemd.services."microvm-virtiofsd@" = {
    after = [ "sops-install-secrets.service" "vm-secrets-prepare.service" ];
    requires = [ "sops-install-secrets.service" "vm-secrets-prepare.service" ];
  };
}
