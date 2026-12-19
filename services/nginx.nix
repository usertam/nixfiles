{ config, ... }:

{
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

    # Refuse clients that name none of the virtual hosts. Their TLS
    # handshake is rejected without a certificate, and plain HTTP closed
    # without a reply.
    virtualHosts."_" = {
      default = true;
      rejectSSL = true;
      locations."/".return = 444;
    };

    # Nginx metrics, served only on a socket for the exporter.
    virtualHosts."nginx-stub-status" = {
      listen = [ { addr = "unix:/run/nginx/stub-status.sock"; } ];
      locations = {
        "= /stub_status" = {
          extraConfig = ''
            stub_status on;
            access_log off;
          '';
        };
        "/".return = 404;
      };
    };
  };

  # Nginx creates its listening socket with the service's umask (group
  # without write); let the exporter in the nginx group connect to it.
  systemd.services.nginx.postStart = ''
    while [ ! -S /run/nginx/stub-status.sock ]; do sleep 0.1; done
    chmod 0660 /run/nginx/stub-status.sock
  '';

  # Nginx only reports stub_status in plain text; the exporter turns it into
  # Prometheus metrics.
  services.prometheus.exporters.nginx = {
    enable = true;
    scrapeUri = "unix:/run/nginx/stub-status.sock:/stub_status";
    # Serve on the socket below, like the node and smartctl exporters.
    extraFlags = [ "--web.systemd-socket" ];
  };

  systemd.sockets.prometheus-nginx-exporter = {
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = "/run/prometheus-nginx-exporter.sock";
      # vmagent is in the node exporter's group already.
      SocketGroup = config.services.prometheus.exporters.node.group;
      SocketMode = "0660";
    };
  };

  # Started on its own, the service has no socket to serve on and fails.
  systemd.services.prometheus-nginx-exporter = {
    requires = [ "prometheus-nginx-exporter.socket" ];
    after = [ "prometheus-nginx-exporter.socket" ];
    serviceConfig = {
      # Reaches nginx's stub_status socket.
      RestrictAddressFamilies = [ "AF_UNIX" ];
      SupplementaryGroups = [ config.services.nginx.group ];
    };
  };

  services.vmagent.prometheusConfig.scrape_configs = [
    {
      job_name = "nginx";
      static_configs = [
        {
          # Scraped through the socket; the target only names the URL.
          targets = [ "nginx-exporter" ];
          labels = {
            instance = config.networking.hostName;
            __unix_socket__ =
              config.systemd.sockets.prometheus-nginx-exporter.socketConfig.ListenStream;
          };
        }
      ];
      metric_relabel_configs = [
        # Drop internal Go runtime and promhttp series.
        {
          source_labels = [ "__name__" ];
          regex = "(go|promhttp)_.*";
          action = "drop";
        }
      ];
    }
  ];
}
