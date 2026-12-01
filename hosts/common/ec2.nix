{ config, lib, pkgs, modulesPath, ... }:

{
  imports = [
    ./nixos.nix
    "${modulesPath}/virtualisation/amazon-image.nix"
    "${modulesPath}/../maintainers/scripts/ec2/amazon-image.nix"
  ];

  # Host identity.
  networking.hostName = lib.mkOverride 900 "ec2";

  # Remove the out-of-tree ENA driver.
  boot.extraModulePackages = lib.mkOverride 90 [ ];

  # Override the default filesystems.
  fileSystems = {
    "/" = {
      device = "/dev/disk/by-label/NIXOS";
      fsType = "ext4";
      autoResize = true;
    };
    "/boot" = {
      device = "/dev/disk/by-label/BOOT";
      fsType = "vfat";
      options = [ "fmask=0077" "dmask=0077" ];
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
