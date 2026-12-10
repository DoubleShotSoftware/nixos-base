{
  pkgs,
  lib,
  config,
  stdenv,
  ...
}:
with lib;
with builtins;
let
  dnsmasq = pkgs.dnsmasq;
  dnsMasqConfig = config.personalConfig.linux.dnsmasq.interfaces;
  cfg = config.personalConfig.linux.dnsmasq;
  stateDir = "/var/lib/dnsmasq";
  etherOptions =
    { ... }:
    {
      options = {
        mac = mkOption {
          type = types.str;
          description = "The mac address";
        };
        hostname = mkOption {
          type = types.str;
          description = "The hostname to bind.";
        };
        ip = mkOption {
          type = types.str;
          description = "The ip address";
        };
      };
    };
  domainOverrideOptions =
    { ... }:
    {
      options = {
        domain = mkOption {
          type = types.str;
          description = "The domain to override DNS resolution for";
          example = "example.com";
        };
        includeSubdomains = mkOption {
          type = types.bool;
          default = false;
          description = "Whether to include subdomains in the override";
        };
        target = mkOption {
          type = types.listOf types.str;
          description = "List of target DNS server IP addresses (IPv4 or IPv6)";
          example = [ "1.1.1.1" "8.8.8.8" ];
        };
      };
    };
  routeOptions =
    { ... }:
    {
      options = {
        destination = mkOption {
          type = types.str;
          description = "Destination network in CIDR notation (e.g., 172.16.128.0/24)";
          example = "172.16.128.0/24";
        };
        gateway = mkOption {
          type = types.str;
          description = "Gateway IP address for this route";
          example = "172.16.1.1";
        };
      };
    };
  dnsMasqInterfaceOptions =
    { ... }:
    {
      options = {
        dhcp = mkOption {
          type = types.bool;
          default = false;
          description = "If interface should act as a dhcp server.";
        };
        interface = mkOption {
          type = types.str;
          description = "Interface to run on";
        };
        lowerRange = mkOption {
          type = types.str;
          description = "The lower IP range for the dhcp pool";
        };
        upperRange = mkOption {
          type = types.str;
          description = "The upper IP range for the dhcp pool";
        };
        listenOn = mkOption {
          type = types.str;
          description = "The IP range for the dhcp server to listen on.";
        };
        leaseTime = mkOption {
          type = types.int;
          description = "Lease time for a dhcp address in hours.";
          default = 12;
        };
        routes = mkOption {
          type = types.listOf (types.submodule routeOptions);
          default = [ ];
          description = "Static routes to push via DHCP option 121 (classless static routes)";
          example = [
            { destination = "172.16.128.0/24"; gateway = "172.16.1.1"; }
            { destination = "192.168.130.0/24"; gateway = "172.16.1.1"; }
          ];
        };
      };
    };
  listenAddresses = ["127.0.0.1"] ++ map (interfaceConfig: interfaceConfig.listenOn) dnsMasqConfig;
  interfaceConfigs = map (
    interfaceConfig:
    "interface:${interfaceConfig.interface},${interfaceConfig.lowerRange},${interfaceConfig.upperRange},${toString interfaceConfig.leaseTime}h"
  ) (filter (c: c.dhcp) dnsMasqConfig);
  hosts = builtins.listToAttrs (
    builtins.map (ether: {
      value = [ ether.hostname ];
      name = ether.ip;
    }) cfg.ethers
  );
  # Generate server directives for domain overrides
  domainServerDirectives = lib.flatten (
    map (override:
      lib.flatten (
        map (target:
          [ "server=/${override.domain}/${target}" ]
          ++ lib.optional override.includeSubdomains "server=/.${override.domain}/${target}"
        ) override.target
      )
    ) cfg.domainOverrides
  );
  # Generate DHCP option 121 (classless static routes) per interface
  # Format: dhcp-option=tag:<interface>,121,<dest>,<gateway>,...
  # When using interface:<name> in dhcp-range, dnsmasq creates a tag matching the interface
  dhcpRouteDirectives = lib.flatten (
    map (interfaceConfig:
      if interfaceConfig.routes == [] then []
      else
        let
          routeEntries = lib.concatMapStringsSep "," (r: "${r.destination},${r.gateway}") interfaceConfig.routes;
        in
          [ "tag:${interfaceConfig.interface},121,${routeEntries}" ]
    ) dnsMasqConfig
  );
  # RFC 1918 / ULA literals. A forwarder at one of these addresses is a private
  # resolver, and a private resolver does not return DNSSEC records for a zone
  # that is signed on the public internet. builtins.match is anchored at both
  # ends, so the pattern needs the trailing .*.
  privateAddressPattern = "^(10\\.|192\\.168\\.|172\\.(1[6-9]|2[0-9]|3[0-1])\\.|f[cd][0-9a-fA-F]{2}:).*";
  isPrivateAddress = addr: builtins.match privateAddressPattern addr != null;
  unvalidatedPrivateOverrides = filter (override:
    (any isPrivateAddress override.target) && !(elem override.domain cfg.dnssec.insecureZones)
  ) cfg.domainOverrides;
in
{
  options.personalConfig.linux.dnsmasq = {
    enable = mkOption {
      type = types.bool;
      default = false;
    };
    dnsServers = mkOption {
      type = types.listOf types.str;
      default = [ ];
    };
    domain = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Local domain suffix. With expand-hosts, dnsmasq appends this to short hostnames.";
      example = "zipline.colo-miami.lan.animus.design";
    };
    interfaces = mkOption {
      default = [ ];
      type = types.listOf (types.submodule dnsMasqInterfaceOptions);
      description = "Configure a interface for dnsmasq.";
    };
    ethers = mkOption {
      default = [ ];
      type = types.listOf (types.submodule etherOptions);
      description = "Configure ethers for dnsmasq.";
    };
    dnssec = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Validate DNSSEC inside dnsmasq (dnsmasq's dnssec option) and ship the
          root trust anchors. When off, dnsmasq forwards without validating
          itself; the upstream resolvers still validate for themselves.
        '';
      };
      insecureZones = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "internal.example.com" "state.example.gov" ];
        description = ''
          Zones whose answers come from a forwarder that cannot return DNSSEC
          records, typically a private or split-horizon resolver reached through
          domainOverrides or a consumer's own server=/<domain>/<address> override,
          but which are signed on the public internet under the same name.

          Each zone is emitted as a dnsmasq negative trust anchor
          (trust-anchor=<domain>), the documented way to make dnsmasq treat a zone
          delegated this way as unsigned. Without it dnsmasq learns from the public
          path that the zone is signed, receives unsigned data from the private
          forwarder, classifies the answer BOGUS and replies SERVFAIL. Names that
          need a denial of existence (NXDOMAIN, NODATA) fail first, and a correct
          NXDOMAIN is degraded to NOERROR/NODATA.
        '';
      };
    };
    domainOverrides = mkOption {
      default = [ ];
      type = types.listOf (types.submodule domainOverrideOptions);
      description = "Configure domain-specific DNS server overrides";
      example = [
        {
          domain = "internal.company.com";
          includeSubdomains = true;
          target = [ "192.168.1.53" "192.168.1.54" ];
        }
        {
          domain = "example.com";
          includeSubdomains = false;
          target = [ "1.1.1.1" "8.8.8.8" ];
        }
      ];
    };
  };
  config = mkIf cfg.enable {
    warnings = lib.optionals cfg.dnssec.enable (map (override:
      ''
        personalConfig.linux.dnsmasq forwards "${override.domain}" to ${concatStringsSep ", " override.target},
        a private resolver that cannot return DNSSEC records, while
        personalConfig.linux.dnsmasq.dnssec.enable is on. dnsmasq learns from the
        public path that this zone is signed, treats the unsigned answer as BOGUS
        and replies SERVFAIL. Add "${override.domain}" to
        personalConfig.linux.dnsmasq.dnssec.insecureZones, or set dnssec.enable = false.
      ''
    ) unvalidatedPrivateOverrides);
    environment.etc."ethers" = {
      text = (lib.concatStringsSep "\n" (map (ether: "${ether.mac} ${ether.hostname}") cfg.ethers));
    };
    # Always generate hosts from ethers for dnsmasq read-ethers to work
    # Uses mkAfter to merge with hosts from other modules (e.g., FVM guest networking)
    networking.hosts = lib.mkAfter hosts;
    services = {
      dnsmasq = {
        enable = true;
        resolveLocalQueries = true;
        settings = {
          no-resolv = true;
          conf-file = lib.optionals cfg.dnssec.enable [
            "${pkgs.dnsmasq}/share/dnsmasq/trust-anchors.conf"
          ];
          dnssec = cfg.dnssec.enable;
          # Negative trust anchors: treat zones forwarded to a private resolver as
          # unsigned (see dnssec.insecureZones).
          trust-anchor = lib.optionals cfg.dnssec.enable cfg.dnssec.insecureZones;
          server = cfg.dnsServers ++ domainServerDirectives;
          read-ethers = true;
          domain-needed = true;
          bogus-priv = true;
          expand-hosts = true;
          cache-size = 10000;
          dhcp-lease-max = 150;
          bind-interfaces = true;
          log-dhcp = true;
          log-queries = true;
          listen-address = lib.concatStringsSep "," listenAddresses;
          dhcp-range = interfaceConfigs;
          dhcp-option = dhcpRouteDirectives;
        } // lib.optionalAttrs (cfg.domain != null) {
          domain = cfg.domain;
        };
      };
    };
  };
}
