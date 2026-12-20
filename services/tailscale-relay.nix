{ config, lib, pkgs, ... }:

{
  # Where derper serves; the derper module itself only knows of ports.
  options.services.tailscale.derper.socket = lib.mkOption {
    type = lib.types.path;
    description = "Unix socket for derper to serve on.";
  };

  # Where coturn takes TCP from nginx; the coturn module has no option for it.
  options.services.coturn.tcp-proxy-socket = lib.mkOption {
    type = lib.types.path;
    description = "Unix socket for coturn to take proxied TCP connections on.";
  };

  config = {
    # Enable tailscale derper server.
    services.tailscale.derper = {
      enable = true;
      configureNginx = true;
      socket = "/run/tailscale-derper/derper.sock";
      # Honor the choice on services.tailscale.package.
      package = config.services.tailscale.package.derper;
      domain = "derp.usertam.dev";
    };

    # Override the systemd derper service.
    systemd.services.tailscale-derper = let
      cfg = config.services.tailscale.derper;
      meshWith = [
        "2406:da1e:0fa5:d900:0158:4e93:688a:2d03"  # castor
        "2406:da1e:0fa5:d901:fb7a:057b:9513:79c9"  # pollux
      ];
      meshPSKFile = "/var/lib/tailscale-derper/mesh-psk";
    in {
      serviceConfig = {
        ExecStart = lib.mkForce (
          "${lib.getExe' cfg.package "derper"}"
          + " -a unix:${cfg.socket}"
          + " -c /var/lib/derper/derper.key"
          + " -hostname=${cfg.domain}"
          + " -stun=false"
          + " -mesh-with=${lib.concatMapStringsSep "," (ip: "${cfg.domain}/${ip}") meshWith}"
          + " -mesh-psk-file=\${CREDENTIALS_DIRECTORY}/mesh-psk"
        );
        LoadCredential = "mesh-psk:${meshPSKFile}";
        # Grants nginx access to the socket.
        Group = config.services.nginx.group;
        RuntimeDirectory = "tailscale-derper";
        RuntimeDirectoryMode = "0750";
        UMask = "0007";
        # Filter the privileged system calls too, as the coturn module does.
        SystemCallFilter = lib.mkForce [ "@system-service" "~@privileged @resources" ];
      };
      unitConfig.ConditionPathExists = meshPSKFile;
      # Restart on a switch, after systemd picks up the new units. If merely
      # stopped first, the old path unit starts the old service right back.
      stopIfChanged = false;
    };

    systemd.paths.tailscale-derper = {
      wantedBy = [ "multi-user.target" ];
      pathConfig.PathExists =
        config.systemd.services.tailscale-derper.unitConfig.ConditionPathExists;
    };

    # Additional settings for nginx.
    services.nginx.virtualHosts = {
      "derp.usertam.dev" = {
        enableACME = true;
        forceSSL = false;
        # Proxy to the socket, in place of the port the module points at.
        locations."/".proxyPass =
          lib.mkForce "http://unix:${config.services.tailscale.derper.socket}";
      };

      # Clients probe for captive portals by IP, naming no virtual host. Pass
      # those on to derper, as only it can answer the challenge in the request.
      "_".locations."= /generate_204".proxyPass =
        "http://unix:${config.services.tailscale.derper.socket}";
    };

    # Enable coturn server for STUN; replacing tailscale's built-in one.
    services.coturn = {
      enable = true;
      # Serve STUN alone, over UDP and TCP.
      no-tls = true;
      # TCP comes by way of nginx, which names the client it proxies for.
      tcp-proxy-socket = "/run/coturn/coturn.sock";
      extraConfig = ''
        stun-only
        tcp-proxy-socket=${config.services.coturn.tcp-proxy-socket}
      '';
    };

    # Override the systemd coturn service.
    systemd.services.coturn.serviceConfig = let
      package = pkgs.coturn.overrideAttrs (prev: {
        patches = (prev.patches or [ ]) ++ [
          # Let coturn take proxied TCP on a unix socket, by tcp-proxy-socket.
          ./pkgs/coturn/0001-tcp-proxy-listen-unix-socket.patch
        ];
      });
    in {
      # Run the patched coturn; the module has no package option to set.
      ExecStart = lib.mkForce "${lib.getExe' package "turnserver"} -c /run/coturn/turnserver.cfg";
      # Grants nginx access to the socket.
      Group = lib.mkForce config.services.nginx.group;
      RuntimeDirectoryMode = lib.mkForce "0750";
      UMask = lib.mkForce "0007";
    };

    # Take STUN over TCP for coturn, with and without TLS, which ends here.
    services.nginx.streamConfig = let
      cert = config.security.acme.certs."derp.usertam.dev".directory;
    in ''
      server {
        listen 0.0.0.0:3478;
        listen [::]:3478;
        listen 0.0.0.0:5349 ssl;
        listen [::]:5349 ssl;
        ssl_certificate ${cert}/fullchain.pem;
        ssl_certificate_key ${cert}/key.pem;
        proxy_pass unix:${config.services.coturn.tcp-proxy-socket};
        proxy_protocol on;
      }
    '';

    # Wait for both IPv4 and IPv6 before reaching network-online.target.
    # To let coturn to enumerate the listening addresses properly.
    networking.dhcpcd.wait = "both";

    # Firewall rules for the relay.
    networking.firewall = {
      allowedTCPPorts = [
        80    # ACME HTTP-01 + DERP captive portal checks
        443   # DERP over TLS
        3478  # Coturn STUN
        5349  # Coturn STUN over TLS
      ];

      allowedUDPPorts = [
        3478  # Coturn STUN
      ];
    };
  };
}
