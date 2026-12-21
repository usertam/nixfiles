{ config, lib, ... }:

{
  services.prometheus.exporters.node = {
    enable = true;
    # The socket unit below takes over; keep this off the network.
    listenAddress = "127.0.0.1";
    enabledCollectors = [
      "processes"
      "ethtool"
      "qdisc"
      "softirqs"
    ];
    # The exporter can't bind a unix socket itself, only serve on one passed
    # in by systemd.
    extraFlags = [ "--web.systemd-socket" ];
  };

  services.prometheus.exporters.systemd = {
    enable = true;
    listenAddress = "127.0.0.1";
    extraFlags = [ "--web.systemd-socket" ];
  };

  systemd.sockets.prometheus-node-exporter = {
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      # Not under the service's RuntimeDirectory, which goes away on stop.
      ListenStream = "/run/prometheus-node-exporter.sock";
      SocketGroup = config.services.prometheus.exporters.node.group;
      SocketMode = "0660";
    };
  };

  systemd.sockets.prometheus-systemd-exporter = {
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = "/run/prometheus-systemd-exporter.sock";
      SocketGroup = config.services.prometheus.exporters.node.group;
      SocketMode = "0660";
    };
  };

  # Started on its own, the service has no socket to serve on and fails.
  systemd.services.prometheus-node-exporter = {
    requires = [ "prometheus-node-exporter.socket" ];
    after = [ "prometheus-node-exporter.socket" ];
  };

  systemd.services.prometheus-systemd-exporter = {
    requires = [ "prometheus-systemd-exporter.socket" ];
    after = [ "prometheus-systemd-exporter.socket" ];
    serviceConfig = {
      # Socket activation only; D-Bus/systemd access is also AF_UNIX.
      RestrictAddressFamilies = lib.mkForce [ "AF_UNIX" ];
    };
  };

  services.vmagent.prometheusConfig.scrape_configs = [
    {
      job_name = "systemd";
      static_configs = [
        {
          # Scraped through the socket; the target only names the URL.
          targets = [ "systemd-exporter" ];
          labels = {
            instance = config.networking.hostName;
            __unix_socket__ =
              config.systemd.sockets.prometheus-systemd-exporter.socketConfig.ListenStream;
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
