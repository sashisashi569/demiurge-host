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
    # It intentionally has no host IP, DHCP, or NAT; guest firewalls and the
    # host bridge filter below allow only the Open Terminal API path.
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

  # Use nftables for the host firewall/NAT as well so guest isolation rules
  # are declarative and checked at build time. Tailscale is forced to its
  # nftables backend in hosts/demiurge-hv/default.nix.
  networking.nftables.enable = true;
  networking.nftables.tables = {
    # Guest -> host traffic arrives on the bridge master interface.
    # Guest root can flush its own nftables, so keep this boundary on the host.
    demiurge-guest-input = {
      family = "inet";
      content = ''
        chain input {
          type filter hook input priority -10; policy accept;

          iifname "vmbr0" ct state established,related accept comment "allow return traffic for host-initiated connections"
          iifname "vmbr0" udp sport 68 udp dport 67 accept comment "DHCPv4 request from guests"
          iifname "vmbr0" udp sport 67 udp dport 68 accept comment "DHCPv4 reply to guests"
          iifname "vmbr0" tcp dport 22 accept comment "SSH from guests"
          iifname "vmbr0" drop comment "block guest-to-host traffic except SSH/DHCP"
          iifname "vmint0" drop comment "no host services on vmint0"
        }
      '';
    };

    # Bridged frames bypass the inet input/forward chains, so isolate the
    # guest TAP ports in the bridge family. Guest root cannot change this.
    demiurge-guest-isolation = {
      family = "bridge";
      content = ''
        chain forward {
          type filter hook forward priority filter; policy accept;

          iifname { "vm-nextcloud", "vm-immich", "vm-open-webui", "vm-term" } drop comment "block guest-to-guest traffic on vmbr0"

          iifname "int-webui" oifname "int-term" ether type arp accept comment "Open WebUI ARP to Open Terminal"
          iifname "int-term" oifname "int-webui" ether type arp accept comment "Open Terminal ARP to Open WebUI"
          iifname "int-webui" oifname "int-term" ether type ip ip saddr 10.78.0.1 ip daddr 10.78.0.2 ip protocol tcp tcp dport 8000 accept comment "Open Terminal API request"
          iifname "int-term" oifname "int-webui" ether type ip ip saddr 10.78.0.2 ip daddr 10.78.0.1 ip protocol tcp tcp sport 8000 accept comment "Open Terminal API response"
          iifname { "int-webui", "int-term" } oifname { "int-webui", "int-term" } drop comment "only Open Terminal API over vmint0"
        }
      '';
    };
  };
}
