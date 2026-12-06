{ pkgs, ... }:
let
  stateDir = "/var/lib/dokuwiki/data";
  authGateway = pkgs.runCommand "authgateway" { nativeBuildInputs = [ pkgs.php84 ]; } ''
    php --syntax-check ${../../pkgs/dokuwiki-authgateway/auth.php}
    mkdir -p "$out"
    cp ${../../pkgs/dokuwiki-authgateway}/* "$out/"
  '';
in
{
  imports = [ (import ./ldap-web-guard.nix [ 8080 ]) ];

  time.timeZone = "Europe/Berlin";
  # tmpfiles creates implicit parents as root. On the user-owned volume
  # this would be an unsafe ownership transition, preventing every child.
  systemd.tmpfiles.rules = [ "d ${stateDir} 0750 dokuwiki caddy - -" ];
  services.dokuwiki = {
    # Keep upstream PHP handling and restrictions on configuration/data files.
    webserver = "caddy";
    sites."wiki.home.arpa" = {
      inherit stateDir;
      usersFile = null;
      plugins = [
        authGateway
        (import ../../pkgs/dokuwiki-translation { inherit pkgs; })
      ];
      templates = [ (import ../../pkgs/dokuwiki-cyberdeck { inherit pkgs; }) ];
      pluginsConfig = {
        authgateway = true;
        translation = true;
        authplain = false;
        authldap = false;
        authad = false;
        authmysql = false;
        authpgsql = false;
      };
      settings = {
        title = "Homelab";
        tagline = "Wissen · Infrastruktur · Betrieb";
        template = "cyberdeck";
        youarehere = true;
        lang = "de";
        baseurl = "https://wiki.home.arpa";
        useacl = true;
        authtype = "authgateway";
        superuser = "@admins";
        securecookie = true;
        rememberme = false;
        disableactions = [
          "register"
          "resendpwd"
          "profile"
          "login"
        ];
        updatecheck = false;
        remote = false;
        sidebar = "sidebar";
        plugin.translation = {
          # German stays at the root: existing URLs and edit history survive.
          translations = "en";
          translateui = true;
          redirectstart = false;
          checkage = true;
          display = "langcode";
          dropdown = false;
        };
      };
      acl = [
        {
          page = "*";
          actor = "@ALL";
          level = "none";
        }
        {
          page = "*";
          actor = "@users";
          level = "delete";
        }
      ];
      poolConfig = {
        pm = "dynamic";
        "pm.max_children" = 4;
        "pm.start_servers" = 1;
        "pm.min_spare_servers" = 1;
        "pm.max_spare_servers" = 2;
        "pm.max_requests" = 500;
      };
      phpOptions = {
        memory_limit = "128M";
        upload_max_filesize = "32M";
        post_max_size = "34M";
      };
    };
  };
  services.caddy = {
    globalConfig = ''
      auto_https off
    '';
    virtualHosts."wiki.home.arpa" = {
      hostName = "http://wiki.home.arpa:8080";
      # Upstream try_files can rewrite a missing private path to doku.php
      # before its deny matcher runs. Always check the original URL.
      extraConfig = ''
        @wiki_private expression {http.request.orig_uri.path}.matches('^/(data|conf|bin|inc|vendor)(/|$)|^/install[.]php(/|$)')
        respond @wiki_private 404
      '';
    };
  };

  # Seed only missing pages. Browser edits and deletions of page contents
  # must never be replaced by a rebuild or a service restart.
  systemd.services.wiki-seed = {
    description = "Seed initial homelab wiki pages without overwriting edits";
    wantedBy = [ "multi-user.target" ];
    before = [ "phpfpm-dokuwiki-wiki.home.arpa.service" ];
    requiredBy = [ "phpfpm-dokuwiki-wiki.home.arpa.service" ];
    after = [ "systemd-tmpfiles-setup.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "dokuwiki";
      Group = "caddy";
      UMask = "0027";
    };
    script = ''
      source=${./wiki-pages}
      while IFS= read -r -d "" page; do
        relative="''${page#"$source"/}"
        target="${stateDir}/pages/$relative"
        if [ ! -e "$target" ]; then
          install -d -m 0750 "$(dirname "$target")"
          # A concurrent creator must not be overwritten either.
          cp --no-clobber "$page" "$target"
          chmod 0640 "$target"
        fi
      done < <(find "$source" -type f -name '*.txt' -print0)
    '';
  };
}
