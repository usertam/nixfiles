{ lib, ... }:

{
  imports = [
    ./common/ec2.nix
    ../services/prometheus.nix
    ../services/vmagent.nix
    ../services/tailscale.nix
    ../services/tailscale-relay.nix
    ../services/nginx.nix
  ];

  # Host identity.
  networking.hostName = lib.mkOverride 500 "castor";

  # Low-latency network tuning.
  boot.kernel.sysctl = {
    "net.core.busy_poll" = 50;
    "net.core.busy_read" = 50;
  };

  # Need a bigger zswap pool.
  boot.zswap.maxPoolPercent = 50;

  # Disable interrupt coalescing on the ENA interface, equivalent to
  # ethtool -C eth0 adaptive-rx off rx-usecs 0 tx-usecs 0.
  # Also apply the 9001 MTU that AWS DHCP advertises; dhcpcd puts it on the
  # routes but leaves the interface at 1500.
  systemd.network.links."10-ena" = {
    matchConfig.Driver = "ena";
    linkConfig = {
      MTUBytes = "9001";
      UseAdaptiveRxCoalesce = false;
      RxCoalesceSec = 0;
      TxCoalesceSec = 0;
    };
  };
}
