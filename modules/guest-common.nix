{ config, lib, pkgs, ... }:

let
  cfg = config.demiurge.guest;
  macFor = seed:
    let
      hash = builtins.hashString "sha256" seed;
    in
    "02:${builtins.substring 0 2 hash}:${builtins.substring 2 2 hash}:${builtins.substring 4 2 hash}:${builtins.substring 6 2 hash}:${builtins.substring 8 2 hash}";
  mac = macFor cfg.vmName;
  privateMac = macFor "${cfg.vmName}-private";
in
{
  options.demiurge.guest = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
    };
    vmName = lib.mkOption {
      type = lib.types.str;
    };
    hostName = lib.mkOption {
      type = lib.types.str;
      default = cfg.vmName;
    };
    mem = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1024;
    };
    vcpu = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1;
    };
    tapId = lib.mkOption {
      type = lib.types.str;
      default = "vm-${cfg.vmName}";
    };
    varLibSize = lib.mkOption {
      type = lib.types.ints.positive;
      default = 10240;
    };
    tailscaleServePort = lib.mkOption {
      type = lib.types.port;
      default = 0;
    };
    tailscale = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to join the Tailscale tailnet from this guest.";
      };
    };
    privateNet = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Attach a second host-only bridge interface for VM-to-VM traffic.";
      };
      tapId = lib.mkOption {
        type = lib.types.str;
        default = "int-${cfg.vmName}";
        description = "Host TAP interface name for the private bridge.";
      };
      address = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Static IPv4 CIDR address on the private bridge interface.";
      };
    };
    shares = lib.mkOption {
      type = lib.types.listOf lib.types.unspecified;
      default = [ ];
    };
    volumes = lib.mkOption {
      type = lib.types.listOf lib.types.unspecified;
      default = [ ];
    };
    writableStoreOverlay = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
    };
  };

  config = lib.mkIf cfg.enable {
    microvm = {
      hypervisor = "qemu";
      mem = cfg.mem;
      vcpu = cfg.vcpu;

      interfaces = [
        {
          type = "tap";
          id = cfg.tapId;
          mac = mac;
          tap.vhost = true;
        }
      ] ++ lib.optional cfg.privateNet.enable {
        type = "tap";
        id = cfg.privateNet.tapId;
        mac = privateMac;
        tap.vhost = true;
      };

      shares = [
        {
          tag = "ro-store";
          source = "/nix/store";
          mountPoint = "/nix/.ro-store";
          proto = "virtiofs";
          readOnly = true;
        }
        {
          tag = "vm-secrets";
          source = "/run/vm-secrets/${cfg.vmName}";
          mountPoint = "/run/vm-secrets";
          proto = "virtiofs";
          readOnly = true;
        }
      ] ++ cfg.shares;

      writableStoreOverlay = lib.mkIf (cfg.writableStoreOverlay != null) cfg.writableStoreOverlay;
      volumes = [
        {
          image = "var-lib.img";
          mountPoint = "/var/lib";
          size = cfg.varLibSize;
          label = "var-lib";
          fsType = "ext4";
        }
      ] ++ cfg.volumes;
    };

    # Enforce read-only mounts in the guest too; virtiofsd is also started
    # with --readonly for these shares.
    fileSystems."/nix/.ro-store".options = [ "ro" ];
    fileSystems."/run/vm-secrets".options = [ "ro" ];

    networking.hostName = cfg.hostName;
    networking.useNetworkd = true;
    networking.useDHCP = true;
    networking.firewall.enable = true;
    networking.firewall.trustedInterfaces = lib.mkIf cfg.tailscale.enable [ "tailscale0" ];

    systemd.network.networks = lib.mkIf cfg.privateNet.enable {
      "10-private-${cfg.vmName}" = {
        matchConfig.MACAddress = privateMac;
        address = [ cfg.privateNet.address ];
        linkConfig.RequiredForOnline = "yes";
        networkConfig = {
          ConfigureWithoutCarrier = true;
          LinkLocalAddressing = "no";
          IPv6AcceptRA = false;
          DHCP = "no";
        };
      };
    };

    services.resolved.enable = true;

    services.tailscale = lib.mkIf cfg.tailscale.enable {
      enable = true;
      openFirewall = true;
      useRoutingFeatures = "none";
      authKeyFile = "/run/vm-secrets/tailscale_authkey";
      # Standard auth keys must not receive OAuth-style query parameters.
      # For OAuth client secrets, set `authKeyParameters.ephemeral = false` here.
      extraUpFlags = [ "--advertise-tags=tag:https" "--accept-dns=true" ];
    };

    systemd.services = lib.mkIf cfg.tailscale.enable {
      tailscaled.unitConfig.RequiresMountsFor = [ "/var/lib" "/run/vm-secrets" ];
      tailscaled-autoconnect.unitConfig.RequiresMountsFor = [ "/var/lib" "/run/vm-secrets" ];
      tailscale-serve = {
        description = "Publish ${cfg.hostName} over Tailscale HTTPS";
        wantedBy = [ "multi-user.target" ];
        after = [ "tailscaled.service" "tailscaled-autoconnect.service" ];
        wants = [ "tailscaled.service" ];
        requires = [ "tailscaled-autoconnect.service" ];
        unitConfig.RequiresMountsFor = [ "/var/lib" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${config.services.tailscale.package}/bin/tailscale serve --bg --yes --https=443 http://127.0.0.1:${toString cfg.tailscaleServePort}";
        };
      };
    };

    environment.systemPackages = with pkgs; [ curl jq ];
    system.stateVersion = "26.11";
  };
}
