{
  services.sanoid = {
    enable = true;
    interval = "hourly";
    datasets = {
      "appdata/apps" = {
        recursive = true;
        autosnap = true;
        autoprune = true;
        daily = 7;
        weekly = 4;
        monthly = 6;
        yearly = 0;
      };
      "storage/media" = {
        recursive = true;
        autosnap = true;
        autoprune = true;
        daily = 7;
        weekly = 4;
        monthly = 6;
        yearly = 0;
      };
      "storage/immich" = {
        recursive = true;
        autosnap = true;
        autoprune = true;
        daily = 7;
        weekly = 4;
        monthly = 6;
        yearly = 0;
      };
      "storage/shares" = {
        recursive = true;
        autosnap = true;
        autoprune = true;
        daily = 7;
        weekly = 4;
        monthly = 6;
        yearly = 0;
      };
      "storage/hoodik" = {
        recursive = true;
        autosnap = true;
        autoprune = true;
        daily = 7;
        weekly = 4;
        monthly = 6;
        yearly = 0;
      };
      "storage/nextcloud" = {
        recursive = true;
        autosnap = true;
        autoprune = true;
        daily = 7;
        weekly = 4;
        monthly = 6;
        yearly = 0;
      };
      "storage/open-webui" = {
        recursive = true;
        autosnap = true;
        autoprune = true;
        daily = 7;
        weekly = 4;
        monthly = 6;
        yearly = 0;
      };
    };
  };

  services.syncoid = {
    enable = true;
    interval = "daily";
    commands.appdata-apps = {
      source = "appdata/apps";
      target = "storage/backups/appdata/apps";
      recursive = true;
    };
  };
}
