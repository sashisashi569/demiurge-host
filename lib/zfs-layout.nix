{
  datasets = {
    "appdata/containers" = {
      mountpoint = "/var/lib/containers";
      properties = { };
    };
    "appdata/apps" = {
      mountpoint = "/srv/apps";
      properties = { };
    };
    "appdata/microvms" = {
      mountpoint = "/var/lib/microvms";
      properties = {
        recordsize = "64K";
        compression = "zstd";
        xattr = "sa";
        acltype = "posixacl";
      };
    };
    "storage/media" = {
      mountpoint = "/srv/storage/media";
      properties = { recordsize = "1M"; };
    };
    "storage/immich" = {
      mountpoint = "/srv/storage/immich";
      properties = {
        recordsize = "1M";
        compression = "zstd";
        xattr = "sa";
        acltype = "posixacl";
      };
    };
    "storage/shares" = {
      mountpoint = "/srv/storage/shares";
      properties = { };
    };
    "storage/backups" = {
      mountpoint = "/srv/storage/backups";
      properties = { };
    };
    "storage/backups/appdata" = {
      mountpoint = "none";
      properties = { };
    };
    "storage/hoodik" = {
      mountpoint = "/srv/storage/hoodik";
      properties = { };
    };
    "storage/nextcloud" = {
      mountpoint = "/srv/storage/nextcloud";
      properties = {
        recordsize = "1M";
        compression = "zstd";
        xattr = "sa";
        acltype = "posixacl";
      };
    };
    "storage/open-webui" = {
      mountpoint = "/srv/storage/open-webui";
      properties = {
        recordsize = "1M";
        compression = "zstd";
        xattr = "sa";
        acltype = "posixacl";
      };
    };
  };
}
