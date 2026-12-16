{ config, ... }:

{
  services.vmagent = {
    enable = true;

    remoteWrite = {
      url = "https://prometheus-prod-37-prod-ap-southeast-1.grafana.net/api/prom/push";
      basicAuthUsername = "3380546";
      basicAuthPasswordFile = "/var/lib/vmagent/grafana-prom-token";
    };

    prometheusConfig = {
      global = {
        scrape_interval = "60s";
        scrape_timeout = "10s";
        external_labels = {
          host = config.networking.hostName;
        };
      };

      scrape_configs = [
        {
          job_name = "node";
          static_configs = [
            {
              # Scraped through the socket; the target only names the URL.
              targets = [ "node-exporter" ];
              labels = {
                instance = config.networking.hostName;
                __unix_socket__ =
                  config.systemd.sockets.prometheus-node-exporter.socketConfig.ListenStream;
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
    };

    extraArgs = [
      # Module leaves vmagent's own HTTP listener on :8429 all-interfaces.
      # Created under the default umask, so only root can connect.
      "-httpListenAddr=unix:/run/vmagent/vmagent.sock"

      # Bound the per-endpoint disk spool (outage tolerance vs disk). At
      # one-node scale, 1GiB of compressed pending blocks is days of outage.
      "-remoteWrite.maxDiskUsagePerURL=1GiB"
    ];
  };

  systemd.services.vmagent.serviceConfig = {
    # Holds the HTTP listener socket.
    RuntimeDirectory = "vmagent";
    # Grants access to the node exporter socket.
    SupplementaryGroups = [ config.services.prometheus.exporters.node.group ];
  };

  # The token lives on tmpfs and is deployed out-of-band, so it may not
  # exist at boot. Skip starting until it does, then let the path unit
  # start vmagent the moment the key lands.
  systemd.services.vmagent.unitConfig.ConditionPathExists =
    config.services.vmagent.remoteWrite.basicAuthPasswordFile;

  systemd.paths.vmagent = {
    wantedBy = [ "multi-user.target" ];
    pathConfig.PathExists =
      config.services.vmagent.remoteWrite.basicAuthPasswordFile;
  };
}
