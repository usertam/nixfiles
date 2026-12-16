{ inputs, config, pkgs, ... }:

{
  imports = [
    inputs.niks3.nixosModules.niks3
  ];

  services.niks3 = {
    enable = true;

    serverPackage = pkgs.newScope
      inputs.niks3.packages.${pkgs.stdenv.hostPlatform.system}
      ./pkgs/niks3-server/package.nix { };

    cacheUrl = "https://cache.usertam.dev";
    serverUrl = "https://niks3.usertam.dev";

    s3 = {
      endpoint = "98c7fa0ff64c0acb3bcafb1cfd60e43f.r2.cloudflarestorage.com";
      bucket = "niks3";
      region = "auto";
      accessKeyFile = "/var/lib/niks3/s3-access-key";
      secretKeyFile = "/var/lib/niks3/s3-secret-key";
    };

    apiTokenFile = "/var/lib/niks3/api-token";
    signKeyFiles = [ "/var/lib/niks3/nix-sign-key" ];

    oidc.providers = {
      github = {
        issuer = "https://token.actions.githubusercontent.com";
        audience = "https://niks3.usertam.dev";
        boundClaims = {
          repository = [
            "usertam/nixfiles"
            "usertam/nixfiles-home"
            "usertam/tailscaled-android"
            "usertam/remarkable2"
          ];
        };
      };
    };

    nginx = {
      enable = true;
      domain = "niks3.usertam.dev";
      enableACME = true;
      forceSSL = true;
    };
  };

  systemd.services.niks3 = {
    path = [
      pkgs.coreutils
      config.nix.package
    ];
    preStart = ''
      set -eu
      umask 077

      if [ ! -s ${config.services.niks3.apiTokenFile} ]; then
        ${pkgs.openssl}/bin/openssl rand -hex 32 > ${config.services.niks3.apiTokenFile}
      fi

      if [ ! -s ${builtins.head config.services.niks3.signKeyFiles} ]; then
        nix key generate-secret --key-name cache.usertam.dev-1 > ${builtins.head config.services.niks3.signKeyFiles}
      fi
    '';
    unitConfig = {
      ConditionPathExists = [
        "/var/lib/niks3/s3-access-key"
        "/var/lib/niks3/s3-secret-key"
      ];
    };
  };

  networking.firewall.allowedTCPPorts = [ 80 443 ];
}
