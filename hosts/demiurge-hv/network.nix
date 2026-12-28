{ lib, ... }:

{
  networking.networkmanager.enable = false;
  networking.useNetworkd = true;
  networking.useDHCP = false;
  networking.nameservers = [ "192.168.0.1" "1.1.1.1" ];
  networking.firewall.checkReversePath = "loose";

  systemd.network = {
    enable = true;
    netdevs."10-br0".netdevConfig = {
      Name = "br0";
      Kind = "bridge";
    };
    networks."10-br0" = {
      matchConfig.Name = "br0";
      address = [ "192.168.0.200/24" ];
      gateway = [ "192.168.0.1" ];
      dns = [ "192.168.0.1" ];
      networkConfig.IPv6AcceptRA = true;
    };
    networks."10-eno1" = {
      matchConfig.Name = "eno1";
      networkConfig.Bridge = "br0";
    };

    netdevs."20-vmbr0".netdevConfig = {
      Name = "vmbr0";
      Kind = "bridge";
    };
    networks."20-vmbr0" = {
      matchConfig.Name = "vmbr0";
      addresses = [ { Address = "10.77.0.1/24"; } ];
      linkConfig.RequiredForOnline = "no";
      networkConfig = {
        ConfigureWithoutCarrier = true;
        DHCPServer = true;
        IPv6SendRA = false;
      };
      dhcpServerConfig = {
        PoolOffset = 10;
        PoolSize = 100;
        DefaultLeaseTimeSec = 3600;
        EmitDNS = true;
        DNS = [ "192.168.0.1" "1.1.1.1" ];
        EmitRouter = true;
        Router = [ "10.77.0.1" ];
        EmitTimezone = true;
        Timezone = "Asia/Tokyo";
      };
    };
    networks."20-vm-taps" = {
      matchConfig.Name = "vm-*";
      linkConfig.RequiredForOnline = "no";
      networkConfig.Bridge = "vmbr0";
    };

    # Host-only L2 bridge for the Open WebUI <-> Open Terminal link.
    # It intentionally has no host IP, DHCP, or NAT; guest firewalls allow
    # only the Open Terminal API path between the two VMs.
    netdevs."30-vmint0".netdevConfig = {
      Name = "vmint0";
      Kind = "bridge";
    };
    networks."30-vmint0" = {
      matchConfig.Name = "vmint0";
      linkConfig.RequiredForOnline = "no";
      networkConfig = {
        ConfigureWithoutCarrier = true;
        LinkLocalAddressing = "no";
      };
    };
    networks."30-vm-int-taps" = {
      matchConfig.Name = "int-*";
      linkConfig.RequiredForOnline = "no";
      networkConfig.Bridge = "vmint0";
    };
  };

  networking.nat = {
    enable = true;
    externalInterface = "br0";
    internalInterfaces = [ "vmbr0" ];
  };

  networking.firewall = {
    enable = true;
    interfaces.tailscale0.allowedTCPPorts = [ 22 9090 ];
    interfaces.vmbr0.allowedUDPPorts = [ 67 ];
  };
}
