{
  config,
  lib,
  pkgs,
  ...
}:
with lib;
with builtins;
let
  containerConfig = config.personalConfig.linux.container;
  dockerDaemonSettings = {
    bip = containerConfig.docker.broadcastIp;
    ipv6 = false;
  } // optionalAttrs (containerConfig.docker.defaultAddressPools != []) {
    "default-address-pools" = containerConfig.docker.defaultAddressPools;
  };
  containerEnabled = config.personalConfig.linux.container.enable;
  isDocker =
    config.personalConfig.linux.container.backend == "docker"
    || config.personalConfig.linux.container.backend == "docker-nvidia";
  isPodman = config.personalConfig.linux.container.backend == "podman";
in
{
  options.personalConfig.linux.container = {
    enable = mkOption {
      type = types.bool;
      description = "Enable container support";
      default = false;
    };
    backend = mkOption {
      type = types.enum [
        "podman"
        "docker"
        "docker-nvidia"
      ];
      description = lib.mdDoc "The underlying Docker implementation to use.";
      default = "docker";
    };
    podman = {
      dockerCompat = mkOption {
        type = types.bool;
        description = "Whether to have podman mimic docker with a compatibility layer and tools";
        default = false;
      };
      storageDriver = mkOption {
        type = types.enum [
          "overlay"
          "vfs"
          "devmapper"
          "aufs"
          "btrfs"
          "zfs"
        ];
        default = "overlay";
        description = "The podman storage driver to user.";
      };
    };
    docker = {
      onBoot = mkOption {
        type = types.bool;
        description = lib.mdDoc "Enable on boot.";
        default = true;
      };
      rootless = mkOption {
        type = types.bool;
        description = "Enable rootless mode";
        default = false;
      };
      broadcastIp = mkOption {
        type = types.str;
        # docker0 and the auto-allocated pool below share 192.168.192.0/20,
        # clear of Docker's built-in 172.17-31 pools. Those collided with
        # routed infra addresses: a job network on 172.25.0.0/16 made the host
        # own an address it needed to reach, and the network survives reboots.
        description = lib.mdDoc "The address and prefix of the default docker0 bridge.";
        default = "192.168.200.1/24";
      };
      defaultAddressPools = mkOption {
        type = types.listOf (types.submodule {
          options = {
            base = mkOption {type = types.str;};
            size = mkOption {type = types.ints.positive;};
          };
        });
        # 32 /26 networks (62 hosts each). Set [] to fall back to Docker's
        # built-in 172.17-31 pools.
        default = [
          {
            base = "192.168.192.0/21";
            size = 26;
          }
        ];
        description = lib.mdDoc "Address pools Docker uses for automatically created networks.";
      };
      storageDriver = mkOption {
        type = types.nullOr (
          types.enum [
            "aufs"
            "btrfs"
            "devicemapper"
            "overlay"
            "overlay2"
            "zfs"
          ]
        );
        default = null;
        description = lib.mdDoc ''
          This option determines which Docker storage driver to use. By default
          it let's docker automatically choose preferred storage driver.
        '';
      };
      cAdvisor = mkOption {
        default = false;
        type = types.bool;
        description = "Enable the cadvisor scraper monitoring.";
      };
      networkAccessible = mkOption {
        default = false;
        type = types.bool;
        description = "Whether to publish docker as network accessible.";
      };
    };
  };
  config = lib.mkMerge [
    # Network defaults apply wherever Docker runs, including hosts that set
    # virtualisation.docker.enable directly without personalConfig containers.
    (lib.mkIf config.virtualisation.docker.enable {
      virtualisation.docker.daemon.settings = dockerDaemonSettings;
    })
    (lib.mkIf (containerEnabled && isDocker) {
      virtualisation = {
        oci-containers = {
          backend = "docker";
          containers.watchtower = {
            image = "nickfedor/watchtower:latest";
            volumes = [ "/var/run/docker.sock:/var/run/docker.sock" ];
            autoStart = true;
          };
        };
        docker = {
          enable = true;
          enableOnBoot = containerConfig.docker.onBoot;
          autoPrune = {
            enable = true;
          };
          listenOptions = [
            "/run/docker.sock"
          ]
          ++ (if containerConfig.docker.networkAccessible then [ "0.0.0.0:2375" ] else [ ]);
        };
      };
      # Stop the Watchtower container before Docker is restarted during activation.
      # Without this lifecycle link its cleanup runs after the socket has gone away.
      systemd.services.docker-watchtower = {
        partOf = ["docker.service"];
        requires = ["docker.service"];
      };
      environment.systemPackages = [
        pkgs.docker-compose
        pkgs.docker-buildx
      ];
    })
    (lib.mkIf
      (containerEnabled && isDocker && config.personalConfig.linux.container.docker.storageDriver != null)
      {
        virtualisation.docker.storageDriver = config.personalConfig.linux.container.docker.storageDriver;
      }
    )
    (lib.mkIf (containerEnabled && isPodman) {
      virtualisation = {
        containers = {
          enable = true;
          storage.settings = {
            storage = {
              driver = containerConfig.podman.storageDriver;
              runroot = "/run/containers/storage";
              graphroot = "/var/lib/containers/storage";
            };
          };
        };
        podman = {
          enable = true;
          autoPrune.enable = true;
        };
      };
      environment.systemPackages = with pkgs; [ podman-tui ];
    })
    (lib.mkIf (containerEnabled && isPodman && containerConfig.podman.dockerCompat) {
      environment.systemPackages = with pkgs; [ podman-compose ];
      virtualisation = {
        podman = {
          dockerSocket.enable = true;
          dockerCompat = true;

        };
      };
    })
  ];
}
