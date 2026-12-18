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

  # Configure nginx settings.
  services.nginx = {
    recommendedOptimisation = true;
    recommendedTlsSettings = true;
    recommendedProxySettings = true;

    virtualHosts = {
      # Refuse clients that name none of the virtual hosts. Their TLS
      # handshake is rejected without a certificate, and plain HTTP closed
      # without a reply.
      "_" = {
        default = true;
        rejectSSL = true;
        locations."/".return = 444;
      };

      # Expose ingestion, but keep query and admin APIs off the network.
      "metrics.usertam.dev" = {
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

      "grafana.usertam.dev" = {
        enableACME = true;
        forceSSL = true;
        locations."/" = {
          proxyPass = "http://unix:${config.services.grafana.settings.server.socket}";
          proxyWebsockets = true;
        };
      };

      "mcp.grafana.usertam.dev" = {
        enableACME = true;
        forceSSL = true;
        locations."/".proxyPass = "http://unix:/run/mcp-grafana/mcp-grafana.sock";
      };
    };

    # Provision the check for a bearer token on ingestion.
    preStart = ''
      if [ ! -s /var/lib/nginx/metrics-auth.conf ]; then
        (
          umask 077
          printf 'if ($http_authorization != "Bearer %s") { return 401; }\n' \
            $(${pkgs.openssl}/bin/openssl rand -hex 32) \
              > /var/lib/nginx/metrics-auth.conf
        )
      fi
    '';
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

  # Give Grafana its own database and role in the local PostgreSQL cluster.
  # niks3 already enables PostgreSQL; these lists merge with its declarations.
  services.postgresql = {
    ensureDatabases = [ "grafana" ];
    ensureUsers = [
      {
        name = "grafana";
        ensureDBOwnership = true;
      }
    ];
  };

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
      database = {
        type = "postgres";
        # Local socket + matching OS/DB role name (grafana) uses peer auth.
        host = "/run/postgresql";
        name = "grafana";
        user = "grafana";
        ssl_mode = "disable";
      };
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

  # Enable the Grafana MCP server. It holds no Grafana credentials; every
  # request has to bring its own, and runs as that Grafana user.
  systemd.services.mcp-grafana = {
    description = "Grafana MCP server";
    wantedBy = [ "multi-user.target" ];
    environment = {
      # Requests go over the socket; the URL only names the Host, and
      # fails to resolve should the socket setting ever be ignored.
      GRAFANA_URL = "http://grafana.invalid";
      GRAFANA_UNIX_SOCKET = config.services.grafana.settings.server.socket;
    };
    serviceConfig = {
      ExecStart = lib.concatStringsSep " " [
        (lib.getExe (pkgs.callPackage ../services/pkgs/mcp-grafana/package.nix { }))
        "--transport=streamable-http"
        "--address=unix:/run/mcp-grafana/mcp-grafana.sock"
        # Serve MCP at the root of the virtual host, the only Host accepted.
        "--endpoint-path=/"
        "--allowed-hosts=mcp.grafana.usertam.dev"
        "--require-user-credentials"
        "--usage-stats=disabled"
      ];
      Restart = "on-failure";
      DynamicUser = true;
      # Grants access to the Grafana socket, and nginx to this one.
      Group = config.services.nginx.group;
      RuntimeDirectory = "mcp-grafana";
      RuntimeDirectoryMode = "0750";
      UMask = "0007";
      # Some tools reach grafana.com, so it keeps the network.
      RestrictAddressFamilies = [ "AF_UNIX" "AF_INET" "AF_INET6" ];
      CapabilityBoundingSet = "";
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      PrivateDevices = true;
      ProcSubset = "pid";
      ProtectClock = true;
      ProtectControlGroups = true;
      ProtectHostname = true;
      ProtectKernelLogs = true;
      ProtectKernelModules = true;
      ProtectKernelTunables = true;
      ProtectProc = "invisible";
      RestrictNamespaces = true;
      RestrictRealtime = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [ "@system-service" "~@privileged" ];
    };
  };
}
