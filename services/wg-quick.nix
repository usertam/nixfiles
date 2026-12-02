{ config, lib, pkgs, ... }:

{
  # Include wg-quick@.service and wg-quick.target, fixed /bin/bash.
  systemd.packages = [
    (pkgs.wireguard-tools.overrideAttrs (prev: {
      postFixup = prev.postFixup + ''
        substituteInPlace $out/lib/systemd/system/wg-quick@.service \
          --replace-fail /bin/bash ${lib.getExe pkgs.bashNonInteractive}
      '';
    }))
  ];

  systemd.services."wg-quick@" = {
    path = [
      config.networking.firewall.package
      config.networking.resolvconf.package
    ];
  };

  # One symlink per /etc/wireguard/<dev>.conf, at boot and on daemon-reload.
  systemd.generators.wg-quick-generator = pkgs.writeShellScript "wg-quick-generator" ''
    for conf in /etc/wireguard/*.conf; do
      [[ -e $conf ]] || continue
      name=''${conf##*/}
      name=''${name%.conf}
      [[ $name =~ ^[a-zA-Z0-9_.-]{1,15}$ ]] || continue
      for t in multi-user.target wg-quick.target; do
        ${pkgs.coreutils}/bin/mkdir -p "$1/$t.wants"
        ${pkgs.coreutils}/bin/ln -sf /etc/systemd/system/wg-quick@.service \
          "$1/$t.wants/wg-quick@$name.service"
      done
    done
  '';

  # Same as stock: stop networkd flushing wg-quick's policy rules.
  systemd.network.config.networkConfig.ManageForeignRoutingPolicyRules = lib.mkDefault false;
}
