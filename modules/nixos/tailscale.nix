# Shared Tailscale host module.
#
# Wraps services.tailscale so hosts only declare intent (enable + optional
# sops secret name). The official curl|sh installer is unusable on NixOS.
# With authKeySecret set, upstream's tailscaled-autoconnect registers the
# node on boot and stops re-using the key once the backend is Running.
{
  lib,
  config,
  ...
}:
let
  cfg = config.lucy.tailscale;
  hasAuthKey = cfg.authKeySecret != null;
in
{
  options.lucy.tailscale = {
    enable = lib.mkEnableOption "Tailscale tailnet access";

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Allow inbound traffic from the tailnet (e.g. SSH).";
    };

    authKeySecret = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        sops secret name holding the Tailscale auth key, e.g.
        "tailscale/auth-key". Null means log in manually with `tailscale up`.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !hasAuthKey || config.sops.defaultSopsFile != null;
        message = "lucy.tailscale.authKeySecret needs sops enabled (lucy.secrets.enable)";
      }
    ];

    # Declaration belongs to the module, not to each host.
    sops.secrets = lib.mkIf hasAuthKey {
      ${cfg.authKeySecret} = { };
    };

    services.tailscale = {
      enable = true;
      openFirewall = cfg.openFirewall;
      authKeyFile = lib.mkIf hasAuthKey config.sops.secrets.${cfg.authKeySecret}.path;
    };

    # sops materialises /run/secrets before multi-user.target; be explicit
    # so autoconnect never races the secret setup.
    systemd.services."tailscaled-autoconnect" = lib.mkIf hasAuthKey {
      after = [ "sops-nix.service" ];
      wants = [ "sops-nix.service" ];
    };
  };
}
