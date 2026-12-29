{ lib, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ./network.nix
    ./storage.nix
    ./monitoring.nix
    ../../modules/sudo.nix
    ../../modules/zfs-hotswap.nix
    ../../modules/cockpit.nix
    ../../modules/sops-host.nix
    ../../modules/vm-secrets.nix
    ../../modules/microvm-host.nix
    ../../modules/backup.nix
    ../../modules/deploy.nix
  ];

  nixpkgs.config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [ "open-webui" ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.systemd-boot.configurationLimit = 20;

  networking.hostName = "demiurge-hv";

  time.timeZone = "Asia/Tokyo";
  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "ja_JP.UTF-8";
    LC_IDENTIFICATION = "ja_JP.UTF-8";
    LC_MEASUREMENT = "ja_JP.UTF-8";
    LC_MONETARY = "ja_JP.UTF-8";
    LC_NAME = "ja_JP.UTF-8";
    LC_NUMERIC = "ja_JP.UTF-8";
    LC_PAPER = "ja_JP.UTF-8";
    LC_TELEPHONE = "ja_JP.UTF-8";
    LC_TIME = "ja_JP.UTF-8";
  };

  services.xserver.xkb = {
    layout = "jp";
    variant = "";
  };

  users.users.sashi = {
    isNormalUser = true;
    description = "masked";
    extraGroups = [ "wheel" ];
    packages = with pkgs; [ ];
  };

  environment.systemPackages = with pkgs; [
    vim
    wget
    opencode
    git
    zfs
    jq
    smartmontools
    sops
    age
    ssh-to-age
    curl
  ];

  services.openssh = {
    enable = true;
    # SSH is reachable only through the tailscale0 interface (Tailscale SSH).
    openFirewall = false;
  };
  services.tailscale.enable = true;
  # The host firewall/NAT uses nftables; make tailscaled use nftables too
  # instead of trying to program the (blacklisted) iptables modules.
  systemd.services.tailscaled.environment.TS_DEBUG_FIREWALL_MODE = "nftables";

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };
  nix.optimise.automatic = true;

  system.stateVersion = "26.05";
}
