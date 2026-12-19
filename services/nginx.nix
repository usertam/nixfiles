{ ... }:

{
  # Enable certs with ACME for services behind nginx.
  security.acme = {
    acceptTerms = true;
    defaults.email = "infra@usertam.dev";
  };

  # Configure nginx settings.
  services.nginx = {
    recommendedOptimisation = true;
    recommendedTlsSettings = true;
    recommendedProxySettings = true;

    # Refuse clients that name none of the virtual hosts. Their TLS
    # handshake is rejected without a certificate, and plain HTTP closed
    # without a reply.
    virtualHosts."_" = {
      default = true;
      rejectSSL = true;
      locations."/".return = 444;
    };
  };
}
