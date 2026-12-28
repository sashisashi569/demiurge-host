{ config, lib, pkgs, ... }:

let
  tailnetDomain = "tailf5a4e9.ts.net";
  domain = "nextcloud.${tailnetDomain}";
  requiresMounts = [ "/var/lib" "/var/lib/nextcloud/data" "/mnt/nextcloud-data" "/run/vm-secrets" ];
in
{
  imports = [ ../modules/guest-common.nix ];

  demiurge.guest = {
    vmName = "nextcloud";
    mem = 3072;
    vcpu = 2;
    varLibSize = 20480;
    tailscaleServePort = 80;
    shares = [
      {
        tag = "nextcloud-data";
        source = "/srv/storage/nextcloud";
        mountPoint = "/mnt/nextcloud-data";
        proto = "virtiofs";
      }
    ];
  };

  fileSystems."/var/lib/nextcloud/data" = {
    device = "/mnt/nextcloud-data/data";
    fsType = "none";
    options = [ "bind" "x-systemd.requires-mounts-for=/mnt/nextcloud-data" ];
  };

  users.users.nextcloud.uid = lib.mkForce 33;
  users.groups.nextcloud.gid = lib.mkForce 33;

  services.nextcloud = {
    enable = true;
    hostName = domain;
    package = pkgs.nextcloud35;
    home = "/var/lib/nextcloud";
    maxUploadSize = "16G";
    database.createLocally = true;
    configureRedis = true;
    caching.redis = true;
    config = {
      dbtype = "pgsql";
      dbname = "nextcloud";
      dbuser = "nextcloud";
    };
    settings = {
      trusted_domains = [ domain "localhost" ];
      trusted_proxies = [ "127.0.0.1" "::1" ];
      forwarded_for_headers = [ "HTTP_X_FORWARDED_FOR" ];
      overwritehost = domain;
      overwriteprotocol = "https";
      "overwrite.cli.url" = "https://${domain}";
      default_phone_region = "JP";
    };
  };

  systemd.services.nextcloud-setup = {
    unitConfig.RequiresMountsFor = requiresMounts;
  };
  systemd.services.nextcloud-update-db = {
    unitConfig.RequiresMountsFor = requiresMounts;
  };
  systemd.services.nextcloud-cron = {
    unitConfig.RequiresMountsFor = requiresMounts;
  };
  systemd.services.phpfpm-nextcloud = {
    unitConfig.RequiresMountsFor = requiresMounts;
  };
  systemd.services.postgresql = {
    unitConfig.RequiresMountsFor = [ "/var/lib" ];
  };
  systemd.services.redis-nextcloud = {
    unitConfig.RequiresMountsFor = [ "/var/lib" ];
  };

  systemd.services.nextcloud-admin = {
    description = "Ensure Nextcloud admin user exists with the managed password";
    wantedBy = [ "multi-user.target" ];
    after = [ "nextcloud-setup.service" "postgresql.service" "redis-nextcloud.service" ];
    requires = [ "nextcloud-setup.service" ];
    unitConfig.RequiresMountsFor = requiresMounts;
    path = [ config.services.nextcloud.occ ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "nextcloud";
      Group = "nextcloud";
      LoadCredential = [ "adminpass:/run/vm-secrets/admin_password" ];
    };
    script = ''
      set -euo pipefail
      adminpass="$(cat "$CREDENTIALS_DIRECTORY/adminpass")"
      if nextcloud-occ user:info admin >/dev/null 2>&1; then
        OC_PASS="$adminpass" \
          nextcloud-occ user:resetpassword --password-from-env admin
      else
        OC_PASS="$adminpass" \
          nextcloud-occ user:add --password-from-env --display-name="admin" --group admin admin
      fi
    '';
  };
}
