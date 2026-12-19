{ config, ... }:

{
  # SMART health and attributes of every drive a smartctl scan finds.
  services.prometheus.exporters.smartctl = {
    enable = true;
    # Serve on the socket below, like the node exporter.
    extraFlags = [ "--web.systemd-socket" ];
  };

  systemd.sockets.prometheus-smartctl-exporter = {
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = "/run/prometheus-smartctl-exporter.sock";
      # The exporter runs as a dynamic user, with no group of its own to
      # hand out. vmagent is in the node exporter's already.
      SocketGroup = config.services.prometheus.exporters.node.group;
      SocketMode = "0660";
    };
  };

  # Started on its own, the service has no socket to serve on and fails.
  systemd.services.prometheus-smartctl-exporter = {
    requires = [ "prometheus-smartctl-exporter.socket" ];
    after = [ "prometheus-smartctl-exporter.socket" ];
  };

  services.vmagent.prometheusConfig.scrape_configs = [
    {
      job_name = "smartctl";
      static_configs = [
        {
          # Scraped through the socket; the target only names the URL.
          targets = [ "smartctl-exporter" ];
          labels = {
            instance = config.networking.hostName;
            __unix_socket__ =
              config.systemd.sockets.prometheus-smartctl-exporter.socketConfig.ListenStream;
          };
        }
      ];
      metric_relabel_configs = [
        # Drop internal Go runtime series.
        {
          source_labels = [ "__name__" ];
          regex = "go_.*";
          action = "drop";
        }
        # A drive's current temperature is a sensor like the ones the node
        # job tags; the limits and extremes reported next to it are not.
        {
          source_labels = [ "__name__" "temperature_type" ];
          regex = "smartctl_device_temperature;current";
          target_label = "hw_type";
          replacement = "disk";
        }
      ];
    }
  ];
}
