{
  pkgs,
  wrappers,
  ...
}:
{
  home.packages = [
    (wrappers.wrapperModules.halloy.apply {
      inherit pkgs;
      settings = {
        servers.mireo = {
          server = "mireo.home.arpa";
          port = 6697;
          use_tls = true;
          root_cert_path = "/etc/ssl/certs/lucy-ca.crt";
          nickname = "lucy";
          # soju local auth with Lucy's local password (Pocket-ID-era
          # replacement for the former LLDAP password).
          sasl.plain = {
            username = "lucy";
            password_file = "/run/secrets/halloy/sso-password";
          };
        };
        buffer.chathistory.infinite_scroll = true;
      };
    }).wrapper
  ];
}
