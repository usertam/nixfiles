{ config, lib, pkgs, modulesPath, ... }:

{
  imports = [
    "${modulesPath}/profiles/qemu-guest.nix"
    ./common/nixos.nix
    ../services/prometheus.nix
    ../services/vmagent.nix
    ../services/incus.nix
    ../services/niks3.nix
  ];

  # Host identity.
  networking.hostName = "thaum";

  # Boot.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.kernelParams = [ "console=tty0" "console=ttyS0" ];

  # KVM guest on an AMD EPYC host.
  boot.initrd.availableKernelModules = [
    "virtio_pci" "virtio_scsi" "virtio_blk" "virtio_net"
  ];
  boot.kernelModules = [
    "kvm-amd"
  ];

  # Enable hugepages for postgresql, 512 * 2MiB = 1GiB total.
  boot.kernel.sysctl = {
    "vm.nr_hugepages" = 512;
  };

  # Enable microcode updates.
  hardware.cpu.amd.updateMicrocode = true;
  hardware.enableRedistributableFirmware = true;

  fileSystems = {
    "/" = {
      device = "/dev/disk/by-label/NIXOS";
      fsType = "ext4";
    };
    "/boot" = {
      device = "/dev/disk/by-label/BOOT";
      fsType = "vfat";
    };
  };

  # Ad-hoc, static systemd-networkd config.
  networking.useNetworkd = true;
  systemd.network.networks."10-eth0" = {
    matchConfig.Name = "eth0";
    address = [
      "45.128.220.113/24"
      "2403:2c81:2000:2123::a/64"
    ];
    routes = [
      { Gateway = "45.128.220.1"; }
      # IPv6 gateway sits outside the /64, so it must be treated as on-link.
      { Gateway = "2403:2c81:2000::1"; GatewayOnLink = true; }
    ];
    dns = [
      "1.1.1.1"
      "1.0.0.1"
      "2606:4700:4700::1111"
      "2606:4700:4700::1001"
    ];
  };

  # Enable certs with ACME for services behind nginx.
  security.acme = {
    acceptTerms = true;
    defaults.email = "infra@usertam.dev";
  };

  # Configure global nginx settings.
  services.nginx = {
    recommendedOptimisation = true;
    recommendedTlsSettings = true;
    recommendedProxySettings = true;
  };

  # Enable VictoriaMetrics.
  services.victoriametrics = {
    enable = true;
    listenAddress = "unix:/run/victoriametrics/vm.sock";
  };

  systemd.services.victoriametrics = {
    serviceConfig = {
      Group = config.services.nginx.group;
      RuntimeDirectoryMode = lib.mkForce "0750";
      UMask = "0007";
    };
    postStart = lib.mkForce "";
  };

  # Expose ingestion, but keep query and admin APIs off the network.
  services.nginx.virtualHosts."metrics.usertam.dev" = {
    enableACME = true;
    forceSSL = true;
    # Rejects requests lacking the bearer token.
    extraConfig = "include /var/lib/nginx/metrics-auth.conf;";
    locations = {
      "= /api/v1/write".proxyPass = "http://unix:/run/victoriametrics/vm.sock";
      "= /api/v1/import".proxyPass = "http://unix:/run/victoriametrics/vm.sock";
      "^~ /api/v1/import/".proxyPass = "http://unix:/run/victoriametrics/vm.sock";
      "/".return = 404;
    };
  };

  # Provision the check for a bearer token on ingestion.
  services.nginx.preStart = ''
    if [ ! -s /var/lib/nginx/metrics-auth.conf ]; then
      (
        umask 077
        printf 'if ($http_authorization != "Bearer %s") { return 401; }\n' \
          $(${pkgs.openssl}/bin/openssl rand -hex 32) \
            > /var/lib/nginx/metrics-auth.conf
      )
    fi
  '';

  # Enable Grafana, using VictoriaMetrics as default backend.
  services.grafana = {
    enable = true;
    package = pkgs.grafana.overrideAttrs (prev: {
      postPatch = (prev.postPatch or "") + ''
        # Disable upsell cards.
        substituteInPlace public/app/features/admin/EnterpriseAuthFeaturesCard.tsx \
          --replace-fail 'return true;' 'return false;'
      '';
    });
    settings = {
      server = {
        protocol = "socket";
        socket = "/run/grafana/grafana.sock";
        socket_gid = config.users.groups.nginx.gid;
        socket_mode = "0660";
        domain = "grafana.usertam.dev";
        root_url = "https://grafana.usertam.dev/";
      };
      security = {
        admin_password = "$__file{${config.services.grafana.dataDir}/admin-password}";
        secret_key = "$__file{${config.services.grafana.dataDir}/secret-key}";
      };
      analytics.reporting_enabled = false;
      feature_toggles."grafana.visualDesignRefresh" = true;
      # The datasource plugin is patched, so it has no valid signature.
      plugins.allow_loading_unsigned_plugins = "victoriametrics-metrics-datasource";
    };
    declarativePlugins = [
      (pkgs.callPackage ../services/pkgs/victoriametrics-metrics-datasource/package.nix { })
    ];
    provision = {
      enable = true;
      datasources.settings.datasources = [
        {
          name = "VictoriaMetrics";
          uid = "victoriametrics";
          type = "victoriametrics-metrics-datasource";
          access = "proxy";
          # Queries go over the socket; the URL only names the Host, and
          # fails to resolve should the socket setting ever be ignored.
          url = "http://victoriametrics.invalid";
          jsonData.unixSocket = "/run/victoriametrics/vm.sock";
          isDefault = true;
        }
      ];
    };
  };

  users.users.grafana.extraGroups = [ config.services.nginx.group ];

  systemd.services.grafana.preStart = ''
    set -eu
    umask 077

    if [ ! -s ${config.services.grafana.dataDir}/admin-password ]; then
      ${pkgs.openssl}/bin/openssl rand -hex 32 > ${config.services.grafana.dataDir}/admin-password
    fi

    if [ ! -s ${config.services.grafana.dataDir}/secret-key ]; then
      ${pkgs.openssl}/bin/openssl rand -hex 32 > ${config.services.grafana.dataDir}/secret-key
    fi
  '';

  services.nginx.virtualHosts."grafana.usertam.dev" = {
    enableACME = true;
    forceSSL = true;
    locations."/" = {
      proxyPass = "http://unix:${config.services.grafana.settings.server.socket}";
      proxyWebsockets = true;
    };
  };
}
