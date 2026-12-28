{ config, lib, pkgs, ... }:

let
  tailnetDomain = "tailf5a4e9.ts.net";
  domain = "immich.${tailnetDomain}";
in
{
  imports = [ ../modules/guest-common.nix ];

  demiurge.guest = {
    vmName = "immich";
    mem = 6144;
    vcpu = 2;
    varLibSize = 40960;
    tailscaleServePort = 2283;
    shares = [
      {
        tag = "immich-data";
        source = "/srv/storage/immich";
        mountPoint = "/mnt/immich-data";
        proto = "virtiofs";
      }
    ];
  };

  users.users.immich.uid = lib.mkForce 999;
  users.groups.immich.gid = lib.mkForce 999;

  services.immich = {
    enable = true;
    package = pkgs.immich;
    mediaLocation = "/mnt/immich-data";
    host = "127.0.0.1";
    port = 2283;
    openFirewall = false;
    database = {
      enable = true;
      createDB = true;
    };
    redis.enable = true;
    machine-learning.enable = true;
    settings = {
      newVersionCheck.enabled = false;
      server.externalDomain = "https://${domain}";
    };
    environment = {
      TZ = "Asia/Tokyo";
    };
  };

  systemd.services.postgresql.unitConfig.RequiresMountsFor = [ "/var/lib" ];
  systemd.services.redis-immich.unitConfig.RequiresMountsFor = [ "/var/lib" ];
  systemd.services.immich-server.unitConfig.RequiresMountsFor = [ "/var/lib" "/mnt/immich-data" ];
  systemd.services.immich-machine-learning.unitConfig.RequiresMountsFor = [ "/var/lib" "/mnt/immich-data" ];
}
