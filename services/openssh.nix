{ config, lib, pkgs, ... }:

{
  # Abstract over setting authorized keys per user. We reuse the same key anyway.
  # Warning: this will allow self-login as root if a regular user stores the key on the same system.
  options.users.sshUsers = lib.mkOption {
    type = with lib.types; listOf str;
    default = [ "root" ];
    description = "Users to add the default SSH key to.";
  };

  config = {
    services.openssh = {
      enable = true;
    }
    // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        # PAM's pam_lastlog2 prints the last-login line; avoid a duplicate.
        PrintLastLog = false;
        # Restrict SSH transport to post-quantum hybrid key exchange.
        KexAlgorithms = [
          "mlkem768x25519-sha256"
          "mlkem768nistp256-sha256"
          "sntrup761x25519-sha512"
          "sntrup761x25519-sha512@openssh.com"
        ];
      };
    }
    // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
      extraConfig = ''
        PasswordAuthentication no
        KbdInteractiveAuthentication no
      '';
    };

    users.users = lib.mkIf (config.users.sshUsers != [ ]) (
      builtins.foldl' (
        attr: user:
        attr
        // {
          "${user}".openssh.authorizedKeys.keys = [
            "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMRs9DrnxB9kZIe1ZQXAJrkaiW11dNvANWaxxquXX1x2"
          ];
        }
      ) { } config.users.sshUsers
    );
  };
}
