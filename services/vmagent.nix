{ config, ... }:

let
  tokenFile = "/var/lib/vmagent/metrics-token";
in
{
  services.vmagent = {
    enable = true;

    remoteWrite.url = "https://metrics.usertam.dev/api/v1/write";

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
            # Say what the temperature sensors sit on, after the hw.type terms
            # of OpenTelemetry, so the dashboards need not know how each
            # platform names its sensors. A chip is named after where its
            # device sits, not after its driver.
            {
              source_labels = [ "__name__" "chip" ];
              regex = "node_hwmon_temp_celsius;nvme_.*";
              target_label = "hw_type";
              replacement = "disk";
            }
            # k10temp, on the PCI function every AMD processor has for it.
            {
              source_labels = [ "__name__" "chip" ];
              regex = "node_hwmon_temp_celsius;pci0000:00_0000:00:18_3";
              target_label = "hw_type";
              replacement = "cpu";
            }
            # amdgpu on integrated graphics, the first device behind the
            # processor's internal bridge. The bus number is up to firmware.
            {
              source_labels = [ "__name__" "chip" ];
              regex = "node_hwmon_temp_celsius;0000:00:08_1_0000:[0-9a-f]{2}:00_0";
              target_label = "hw_type";
              replacement = "gpu";
            }
            # spd5118, the SPD hubs of DDR5 modules at their JEDEC addresses.
            {
              source_labels = [ "__name__" "chip" ];
              regex = "node_hwmon_temp_celsius;i2c_.+_005[0-7]";
              target_label = "hw_type";
              replacement = "memory";
            }
            # Wi-Fi radios.
            {
              source_labels = [ "__name__" "chip" ];
              regex = "node_hwmon_temp_celsius;ieee80211_phy.*";
              target_label = "hw_type";
              replacement = "network";
            }
          ];
        }
      ];
    };

    extraArgs = [
      # The module has no option for bearer tokens.
      "-remoteWrite.bearerTokenFile=\${CREDENTIALS_DIRECTORY}/metrics-token"

      # Module leaves vmagent's own HTTP listener on :8429 all-interfaces.
      # Created under the default umask, so only root can connect.
      "-httpListenAddr=unix:/run/vmagent/vmagent.sock"

      # Bound the per-endpoint disk spool (outage tolerance vs disk). At
      # one-node scale, 1GiB of compressed pending blocks is days of outage.
      "-remoteWrite.maxDiskUsagePerURL=1GiB"
    ];
  };

  systemd.services.vmagent.serviceConfig = {
    # Hands the token to the dynamic user.
    LoadCredential = [ "metrics-token:${tokenFile}" ];
    # Holds the HTTP listener socket.
    RuntimeDirectory = "vmagent";
    # Grants access to the node exporter socket.
    SupplementaryGroups = [ config.services.prometheus.exporters.node.group ];
  };

  # The token lives on tmpfs and is deployed out-of-band, so it may not
  # exist at boot. Skip starting until it does, then let the path unit
  # start vmagent the moment the key lands.
  systemd.services.vmagent.unitConfig.ConditionPathExists = tokenFile;

  systemd.paths.vmagent = {
    wantedBy = [ "multi-user.target" ];
    pathConfig.PathExists = tokenFile;
  };

  # Restart on a switch, after systemd picks up the new units. If merely
  # stopped first, the old path unit starts the old service right back.
  systemd.services.vmagent.stopIfChanged = false;
}
