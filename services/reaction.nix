{ config, lib, pkgs, ... }:

{
  services.reaction = {
    enable = true;
    runAsRoot = false;

    settings = {
      patterns.ip = {
        type = "ip";
        ignore = [ "127.0.0.1" "::1" ];
        ignorecidr = [
          "10.0.0.0/8"
          "172.16.0.0/12"
          "192.168.0.0/16"
          "100.64.0.0/10"
          "169.254.0.0/16"
          "fc00::/7"
          "fe80::/10"
        ];
      };

      plugins = {
        ipset.enable = false;
        virtual.enable = false;
        nftables.enable = true;
      };

      streams.ssh = {
        cmd = [
          "${config.systemd.package}/bin/journalctl"
          "-fn0"
          "-o"
          "cat"
          "-u"
          "sshd.service"
        ];
        filters.failedlogin = {
          # From upstream reaction's SSH example.
          regex = [
            "authentication failure;.*rhost=<ip>"
            "Failed password for .* from <ip>"
            "Connection from <ip> port [0-9]*: invalid format"
            "Invalid user .* from <ip>"
            "Connection (reset|closed) by (authenticating|invalid) user .* <ip> port"
            "Connection (reset|closed) by <ip> port"
            "Disconnected from .* <ip> .*preauth"
            "Disconnecting .* <ip> .*preauth"
            "Timeout before authentication for <ip>"
            "Received disconnect from <ip> .*preauth"
            "Unable to negotiate with <ip> .*preauth"
          ];
          retry = 3;
          retryperiod = "6h";
          actions = {
            ban = {
              type = "nftables";
              options = {
                set = "ssh";
                action = "add";
              };
            };
            unban = {
              type = "nftables";
              options = {
                set = "ssh";
                action = "delete";
              };
              after = "48h";
            };
          };
        };
      };
    };
  };

  users.users.reaction.extraGroups = [ "systemd-journal" ];

  systemd.services.reaction.unitConfig.ConditionCapability = "CAP_NET_ADMIN";
  systemd.services.reaction.serviceConfig = {
    CapabilityBoundingSet = [
      "CAP_NET_ADMIN"
      "CAP_NET_RAW"
      "CAP_PERFMON"
      "CAP_DAC_READ_SEARCH"
    ];
    AmbientCapabilities = [
      "CAP_NET_ADMIN"
      "CAP_NET_RAW"
      "CAP_PERFMON"
      "CAP_DAC_READ_SEARCH"
    ];
  };
  systemd.services.reaction.path = [ pkgs.nftables ];
}
