{
  services.smartd = {
    enable = true;
    defaults.monitored = "-a -o on -S on -n standby,q";
  };
}
