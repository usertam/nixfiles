{ config, lib, pkgs, ... }:

let
  tokenFile = "/var/lib/vmagent/metrics-token";
  prometheusConfig = (pkgs.formats.yaml { }).generate "vmagent-prometheus.yaml" {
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
            targets = [
              "${config.services.prometheus.exporters.node.listenAddress}:${toString config.services.prometheus.exporters.node.port}"
            ];
            labels = {
              instance = config.networking.hostName;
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
          # Say what the temperature sensors sit on, in the hw.type terms
          # of OpenTelemetry, so the dashboards need not know how each
          # platform names its sensors.
          {
            source_labels = [ "__name__" "sensor" ];
            regex = "node_thermal_temperature_celsius;.*tdie.*";
            target_label = "hw_type";
            replacement = "cpu";
          }
          {
            source_labels = [ "__name__" "sensor" ];
            regex = "node_thermal_temperature_celsius;gas gauge battery.*";
            target_label = "hw_type";
            replacement = "battery";
          }
          {
            source_labels = [ "__name__" "sensor" ];
            regex = "node_thermal_temperature_celsius;NAND.*";
            target_label = "hw_type";
            replacement = "physical_disk";
          }
        ];
      }
    ];
  };
in
{
  launchd.daemons.vmagent = {
    script = ''
      /bin/mkdir -p /var/lib/vmagent /var/run/vmagent
      exec ${lib.getExe pkgs.vmagent} \
        -remoteWrite.url=https://metrics.usertam.dev/api/v1/write \
        -remoteWrite.bearerTokenFile=${tokenFile} \
        -remoteWrite.tmpDataPath=/var/lib/vmagent/remote_write_tmp \
        -remoteWrite.maxDiskUsagePerURL=1GiB \
        -httpListenAddr=unix:/var/run/vmagent/vmagent.sock \
        -promscrape.config=${prometheusConfig}
    '';

    serviceConfig = {
      # The token is deployed out-of-band, so it may not exist at boot.
      # Start when it appears and stop if it is removed.
      KeepAlive.PathState.${tokenFile} = true;
      RunAtLoad = false;
      StandardOutPath = "/var/log/vmagent.log";
      StandardErrorPath = "/var/log/vmagent.log";
      # Keep the spool and root-only HTTP socket private.
      Umask = 63; # 077 in octal; property lists only support decimal.
    };
  };
}
