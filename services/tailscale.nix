{ lib, pkgs, ... }:

{
  services.tailscale = {
    enable = true;
    package = pkgs.tailscale.overrideAttrs (prev: {
      doCheck = if pkgs.stdenv.hostPlatform.system == "aarch64-darwin" then false else prev.doCheck;
    } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
      # Tailscale SSH logs the full command line; drop the arguments.
      postPatch = (prev.postPatch or "") + ''
        substituteInPlace ssh/tailssh/incubator.go \
          --replace-fail ': %+v", cmd.Args)' '")'
      '';
    });
  } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
    extraDaemonFlags = [
      "--no-logs-no-support"
    ];
    extraSetFlags = [
      "--ssh"
    ];
  };
}
