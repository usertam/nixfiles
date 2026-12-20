{ config, lib, pkgs, modulesPath, ... }:

{
  imports = [
    ./common/nixos.nix
    "${modulesPath}/virtualisation/amazon-image.nix"
    "${modulesPath}/../maintainers/scripts/ec2/amazon-image.nix"
    ../services/prometheus.nix
    ../services/vmagent.nix
    ../services/tailscale.nix
    ../services/tailscale-relay.nix
    ../services/nginx.nix
  ];

  # Host identity.
  networking.hostName = "pollux";

  # Upgrade ahead of castor, so the DERP pair never reboots together.
  system.autoUpgrade.dates = "02:40";

  # Remove the out-of-tree ENA driver.
  boot.extraModulePackages = lib.mkOverride 90 [ ];

  # Lightsail x86_64 boots legacy BIOS from a Nitro NVMe disk.
  boot.loader.grub.device = lib.mkForce "/dev/nvme0n1";

  # nixos-infect on Lightsail labels the root filesystem "nixos".
  fileSystems = {
    "/" = {
      device = "/dev/disk/by-label/nixos";
      fsType = "ext4";
      autoResize = true;
    };
  };

  # Lightsail has no IAM instance profile for the SSM agent.
  services.amazon-ssm-agent.enable = lib.mkForce false;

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

  # Resolve the limine biosDevice conflict with qemu-vm in the vm variant.
  virtualisation.vmVariant = { config, ... }: {
    boot.loader.limine.biosDevice = lib.mkForce config.virtualisation.bootLoaderDevice;
  };

  # Extend the image build to produce the extra zst image. Upstream reverted the
  # systemd-repart image for 26.11 and will land it again, so handle both builders.
  system.build.release =
    let
      prev = config.system.build.amazonImage;
      compress = image: ''
        ${lib.getExe pkgs.zstd} -T$NIX_BUILD_CORES ${image}
        echo "file vpc ${image}.zst" >> $out/nix-support/hydra-build-products
      '';
    in
      if prev ? overrideAttrs then
        prev.overrideAttrs (prev: {
          postInstall = (prev.postInstall or "") + compress "$out/${config.image.filePath}";
        })
      else
        # Hack around the QEMU VM builder, which has no overrideAttrs.
        pkgs.stdenv.mkDerivation ((lib.filterAttrs (k: _: k != "QEMU_OPTS") prev.drvAttrs) // {
          postVM = prev.postVM + compress "$diskImage";
          # Unset kvm; breaks on aarch64 runners.
          requiredSystemFeatures = [ ];
        });
}
