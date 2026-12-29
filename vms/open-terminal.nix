{ lib, pkgs, inputs, ... }:

let
  tailnetDomain = "tailf5a4e9.ts.net";
  domain = "open-webui.${tailnetDomain}";
  certFile = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
  privateIp = "10.78.0.2";
  webuiPrivateIp = "10.78.0.1";
  unstable = inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system};
  # nixos-unstable's mouseinfo/pyscreeze derivations have stale version labels
  # relative to their sources, which breaks pyautogui's build-time checks.
  unstablePythonPackages = unstable.python3Packages.overrideScope (self: super: {
    mouseinfo = super.mouseinfo.overridePythonAttrs (old: {
      version = "0.1.4";
    });
    pyscreeze = super.pyscreeze.overridePythonAttrs (old: {
      version = "0.1.28";
    });
  });
  # Follow nixpkgs-unstable, pinned locally to 0.19.3 until nixos-unstable
  # carries that release (it is currently 0.19.1). Remove this override once
  # unstable.open-terminal is 0.19.3 or newer.
  openTerminal = (unstable.open-terminal.override {
    python3Packages = unstablePythonPackages;
  }).overridePythonAttrs (old: {
    version = "0.19.3";
    src = unstable.fetchFromGitHub {
      owner = "open-webui";
      repo = "open-terminal";
      tag = "v0.19.3";
      hash = "sha256-15ppcNV1dYCd0jBcA8ZvLIPqHeGQgMC3NTTRNhwjXBE=";
    };
    # Nix wrapper adds dependencies to sys.path inside the open-terminal
    # script only; Chrome's `python -c` shim otherwise cannot import
    # open_terminal. Pass the running interpreter's sys.path to the shim.
    patches = (old.patches or [ ]) ++ [ ../pkgs/open-terminal-pythonpath.patch ];
  });
in
{
  imports = [ ../modules/guest-common.nix ];

  demiurge.guest = {
    vmName = "open-terminal";
    mem = 4096;
    vcpu = 2;
    varLibSize = 10240;
    tapId = "vm-term";
    tailscale.enable = false;
    privateNet = {
      enable = true;
      tapId = "int-term";
      address = "${privateIp}/30";
    };
    writableStoreOverlay = "/nix/.rw-store";
    shares = [
      {
        tag = "open-terminal-workspace";
        source = "/srv/storage/open-webui/workspace";
        mountPoint = "/mnt/workspace";
        proto = "virtiofs";
      }
    ];
    volumes = [
      {
        image = "nix-overlay.img";
        mountPoint = "/nix/.rw-store";
        size = 20480;
        label = "nix-overlay";
        fsType = "ext4";
      }
    ];
  };

  users.users.agent = {
    isNormalUser = true;
    uid = 1000;
    group = "agent";
    home = "/mnt/workspace";
    createHome = false;
    shell = pkgs.bash;
  };
  users.groups.agent.gid = 1000;

  nix = {
    settings = {
      experimental-features = [ "nix-command" "flakes" ];
      # Treat the interactive agent as untrusted: it may build, but cannot
      # override sandbox/build-users-group/trusted settings via NIX_CONFIG.
      sandbox = true;
      build-dir = "/nix/.rw-store/nix-build";
      build-users-group = "nixbld";
      trusted-users = lib.mkForce [ "root" ];
      allowed-users = [ "root" "agent" ];
      accept-flake-config = false;
      ssl-cert-file = certFile;
    };
    registry.nixpkgs.flake = inputs.nixpkgs;
    optimise.automatic = false;
    gc.automatic = false;
  };

  # Defensive second layer: restrict device nodes the agent does not need
  # (nested KVM/vhost/vsock/tun/fuse) so an escalation in the guest cannot
  # reach additional kernel/device attack surface.
  services.udev.extraRules = ''
    ACTION=="add|change", KERNEL=="kvm", GROUP="root", MODE="0600"
    ACTION=="add|change", KERNEL=="vhost-*", GROUP="root", MODE="0600"
    ACTION=="add|change", KERNEL=="vsock", GROUP="root", MODE="0600"
    ACTION=="add|change", KERNEL=="tun", GROUP="root", MODE="0600"
    ACTION=="add|change", KERNEL=="fuse", GROUP="root", MODE="0600"
    ACTION=="add|change", KERNEL=="udmabuf", GROUP="root", MODE="0600"
  '';

  environment.systemPackages = with pkgs; [
    nix
    git
    ripgrep
    curl
    jq
    python3
    chromium
    openTerminal
  ];

  environment.sessionVariables.SSL_CERT_FILE = certFile;

  # Japanese glyphs for Chromium, screenshots, PDFs, and terminal UI.
  fonts.packages = with pkgs; [
    noto-fonts-cjk-sans
    noto-fonts-cjk-serif
  ];

  networking.nftables.enable = true;
  networking.firewall.allowPing = false;
  networking.firewall.extraInputRules = ''
    udp sport 67 udp dport 68 accept comment "DHCPv4 client"
    ip saddr ${webuiPrivateIp} tcp dport 8000 accept comment "Open Terminal API from Open WebUI"
  '';
  networking.nftables.tables.demiurge-terminal-egress = {
    family = "inet";
    content = ''
      chain output {
        type filter hook output priority filter; policy accept;
        ip daddr 10.77.0.1 accept comment "DHCP/NAT gateway"
        ip daddr 10.77.0.0/24 drop comment "block direct access to other guests"
        ip daddr 100.64.0.0/10 drop comment "no Tailscale inter-VM path"
        ip6 daddr fe80::/10 drop comment "no IPv6 link-local guest-to-guest path"
        ip6 daddr fd7a:115c:a1e0::/48 drop comment "no Tailscale IPv6 inter-VM path"
        ip daddr ${webuiPrivateIp} ct state new drop comment "Terminal must not initiate connections to WebUI"
      }
    '';
  };

  systemd.tmpfiles.rules = [
    "d /nix/.rw-store/nix-build 0755 root root -"
  ];

  systemd.services.nix-daemon.unitConfig.RequiresMountsFor = [ "/nix/.rw-store" "/var/lib" ];

  systemd.services.open-terminal-init = {
    description = "Initialize Open Terminal state";
    wantedBy = [ "multi-user.target" ];
    before = [ "open-terminal.service" ];
    unitConfig.RequiresMountsFor = [ "/var/lib" "/mnt/workspace" "/nix/.rw-store" "/run/vm-secrets" ];
    path = [ pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "root";
    };
    script = ''
      set -eu
      install -d -o 1000 -g 1000 -m 0750 /mnt/workspace
      install -d -o 0 -g 0 -m 0755 /nix/.rw-store/nix-build
    '';
  };

  systemd.services.open-terminal = {
    description = "Open Terminal API for Open WebUI";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" "open-terminal-init.service" "nix-daemon.service" ];
    wants = [ "network-online.target" ];
    requires = [ "open-terminal-init.service" ];
    unitConfig.RequiresMountsFor = [ "/var/lib" "/mnt/workspace" "/nix/.rw-store" "/run/vm-secrets" ];
    environment = {
      HOME = "/mnt/workspace";
      PATH = lib.mkForce "/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin";
      OPEN_TERMINAL_ENABLE_BROWSER = "true";
      OPEN_TERMINAL_ENABLE_DESKTOP = "false";
      OPEN_TERMINAL_ENABLE_AGENTS = "false";
      OPEN_TERMINAL_BROWSER_MODE = "managed";
      OPEN_TERMINAL_BROWSER_EXECUTABLE = "${pkgs.chromium}/bin/chromium";
      OPEN_TERMINAL_FILE_BROWSER_ROOT = "/mnt/workspace";
      OPEN_TERMINAL_CORS_ALLOWED_ORIGINS = "https://${domain}";
      SSL_CERT_FILE = certFile;
      TZ = "Asia/Tokyo";
      PYTHONUNBUFFERED = "1";
    };
    serviceConfig = {
      Type = "simple";
      User = "agent";
      Group = "agent";
      WorkingDirectory = "/mnt/workspace";
      EnvironmentFile = "/run/vm-secrets/open-terminal-env";
      ExecStart = "${openTerminal}/bin/open-terminal run --host ${privateIp} --port 8000";
      Restart = "on-failure";
      RestartSec = 3;
    };
  };
}
