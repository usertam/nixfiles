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
    ];
  };

  # programs/nix.nix mkForces knownUsers/knownGroups empty to dodge a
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
