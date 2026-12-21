{ config, lib, pkgs, system, ... }:

{
  services.prometheus.exporters.node = {
    enable = true;
    # Only darwin serves here; on linux the socket unit below takes over.
    listenAddress = "127.0.0.1";
    enabledCollectors = lib.optionals pkgs.stdenv.hostPlatform.isLinux [
      "systemd"
      "processes"
      "ethtool"
      "qdisc"
      "softirqs"
    ];
    # The exporter can't bind a unix socket itself, only serve on one passed
    # in by systemd. The flag does not exist outside linux.
    extraFlags = lib.optionals pkgs.stdenv.hostPlatform.isLinux [
      "--web.systemd-socket"
    ]
    # Takes the metrics darwin has no collector for, see below.
    ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
      "--collector.textfile.directory=/var/lib/prometheus-node-exporter/textfile"
    ];
  };

  # services/nix.nix mkForces knownUsers/knownGroups empty to dodge a
  # nix-darwin bug (nixbld entries declared unconditionally); match that
  # priority so the exporter user/group still get created and managed.
  users = lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
    knownUsers = lib.mkForce [ "_prometheus-node-exporter" ];
    knownGroups = lib.mkForce [ "_prometheus-node-exporter" ];
  };
}
// lib.optionalAttrs (lib.systems.elaborate system).isLinux {
  systemd.sockets.prometheus-node-exporter = {
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      # Not under the service's RuntimeDirectory, which goes away on stop.
      ListenStream = "/run/prometheus-node-exporter.sock";
      SocketGroup = config.services.prometheus.exporters.node.group;
      SocketMode = "0660";
    };
  };

  # Started on its own, the service has no socket to serve on and fails.
  systemd.services.prometheus-node-exporter = {
    requires = [ "prometheus-node-exporter.socket" ];
    after = [ "prometheus-node-exporter.socket" ];
  };
}
// lib.optionalAttrs (lib.systems.elaborate system).isDarwin {
  # The processes collector is linux-only. Stitch its counts in from top,
  # under the same names, through the textfile collector.
  launchd.daemons.prometheus-node-exporter-processes = {
    script = ''
      set -euo pipefail
      /bin/mkdir -p /var/lib/prometheus-node-exporter/textfile
      cd /var/lib/prometheus-node-exporter/textfile

      # Processes: 766 total, 3 running, 763 sleeping, 2957 threads
      # States no process is in are left out, so read them by name.
      /usr/bin/top -l 1 -n 0 | /usr/bin/awk '
        function metric(name, help, value) {
          printf "# HELP %s %s\n# TYPE %s gauge\n%s %d\n", name, help, name, name, value
        }
        $1 == "Processes:" {
          for (i = 2; i < NF; i += 2) { sub(",", "", $(i + 1)); n[$(i + 1)] = $i }
          if (!("total" in n && "threads" in n)) exit
          metric("node_processes_pids", "Number of PIDs", n["total"])
          metric("node_processes_threads", "Allocated threads in system", n["threads"])
          metric("node_procs_running", "Number of processes in runnable state.", n["running"])
          ok = 1
        }
        END { exit !ok }
      ' > processes.prom.tmp

      # Only *.prom is read; rename so a scrape never sees a partial file.
      /bin/mv processes.prom.tmp processes.prom
    '';

    serviceConfig = {
      UserName = "_prometheus-node-exporter";
      GroupName = "_prometheus-node-exporter";
      RunAtLoad = true;
      # Matches the scrape interval of vmagent.
      StartInterval = 60;
    };
  };
}
