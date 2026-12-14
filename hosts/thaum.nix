{ config, lib, pkgs, modulesPath, ... }:

{
  imports = [
    "${modulesPath}/profiles/qemu-guest.nix"
    ./common/nixos.nix
    ../services/monitoring.nix
    ../services/incus.nix
    ../services/niks3.nix
  ];

  # Host identity.
  networking.hostName = "thaum";

  # Boot.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.kernelParams = [ "console=tty0" "console=ttyS0" ];

  # KVM guest on an AMD EPYC host.
  boot.initrd.availableKernelModules = [
    "virtio_pci" "virtio_scsi" "virtio_blk" "virtio_net"
  ];
  boot.kernelModules = [
    "kvm-amd"
  ];

  # Enable hugepages for postgresql, 512 * 2MiB = 1GiB total.
  boot.kernel.sysctl = {
    "vm.nr_hugepages" = 512;
  };

  # Enable microcode updates.
  hardware.cpu.amd.updateMicrocode = true;
  hardware.enableRedistributableFirmware = true;

  fileSystems = {
    "/" = {
      device = "/dev/disk/by-label/NIXOS";
      fsType = "ext4";
    };
    "/boot" = {
      device = "/dev/disk/by-label/BOOT";
      fsType = "vfat";
    };
  };

  # Ad-hoc, static systemd-networkd config.
  networking.useNetworkd = true;
  systemd.network.networks."10-eth0" = {
    matchConfig.Name = "eth0";
    address = [
      "45.128.220.113/24"
      "2403:2c81:2000:2123::a/64"
    ];
    routes = [
      { Gateway = "45.128.220.1"; }
      # IPv6 gateway sits outside the /64, so it must be treated as on-link.
      { Gateway = "2403:2c81:2000::1"; GatewayOnLink = true; }
    ];
    dns = [
      "1.1.1.1"
      "1.0.0.1"
      "2606:4700:4700::1111"
      "2606:4700:4700::1001"
    ];
  };

  # Enable certs with ACME for services behind nginx.
  security.acme = {
    acceptTerms = true;
    defaults.email = "infra@usertam.dev";
  };

  services.victoriametrics = {
    enable = true;
    listenAddress = "unix:/run/victoriametrics/vm.sock";
  };

  systemd.services.victoriametrics = {
    serviceConfig = {
      Group = config.services.nginx.group;
      RuntimeDirectoryMode = lib.mkForce "0750";
      UMask = "0007";
    };
    postStart = lib.mkForce "";
  };

  services.nginx.virtualHosts."metrics.usertam.dev" = {
    enableACME = true;
    forceSSL = true;
    locations."/".proxyPass = "http://unix:/run/victoriametrics/vm.sock";
  };
}
