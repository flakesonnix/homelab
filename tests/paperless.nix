{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.documents.config.config;
  imagePython = pkgs.python3.withPackages (ps: [ ps.pillow ]);
  scan = pkgs.writeText "paperless-test-scan.py" ''
    from PIL import Image, ImageDraw, ImageFont

    image = Image.new("RGB", (1654, 2339), "white")
    draw = ImageDraw.Draw(image)
    font = ImageFont.truetype(
        "${pkgs.dejavu_fonts}/share/fonts/truetype/DejaVuSans.ttf", 55
    )
    draw.multiline_text(
        (140, 200),
        "Paperless regression invoice\nRechnung Dezember 2026\nTotal amount 123 EUR",
        fill="black", font=font, spacing=40,
    )
    image.save("/data/paperless/consume/regression.png", dpi=(200, 200))
  '';
in
assert host.microvm.vms.documents.autostart;
assert guest.services.paperless.enable;
assert guest.services.redis.servers.paperless.enable;
assert !guest.services.postgresql.enable;
assert guest.services.paperless.dataDir == "/data/paperless";
assert guest.services.paperless.mediaDir == "/data/paperless/media";
assert guest.services.paperless.consumptionDir == "/data/paperless/consume";
assert guest.services.paperless.settings.PAPERLESS_DBENGINE == "sqlite";
assert guest.services.paperless.settings.PAPERLESS_OCR_LANGUAGE == "deu+eng";
assert guest.services.paperless.settings.PAPERLESS_ENABLE_HTTP_REMOTE_USER_API;
assert guest.services.paperless.settings.PAPERLESS_DISABLE_REGULAR_LOGIN;
assert !(guest.services.paperless.settings ? PAPERLESS_AUTO_LOGIN_USERNAME);
assert !(guest.systemd.services ? paperless);
assert lib.hasInfix "web-only" guest.networking.firewall.extraCommands;
# Paperless trusts Remote-User with regular login disabled, so the
# host vhost must strip client-supplied identity headers and mint
# them via ldap-guard forward_auth (Token API bypass aside).
assert lib.hasInfix "request_header -Remote-User"
  host.services.caddy.virtualHosts."https://paperless.home.arpa".extraConfig;
assert lib.hasInfix "forward_auth 127.0.0.1:9099"
  host.services.caddy.virtualHosts."https://paperless.home.arpa".extraConfig;
assert lib.hasInfix "reverse_proxy ${(import ../hosts/mireo/vm-ips.nix).paperless}:28981"
  host.services.caddy.virtualHosts."https://paperless.home.arpa".extraConfig;
assert lib.any (
  volume:
  volume.image == "paperless-data.img"
  && volume.mountPoint == "/data/paperless"
  && volume.size == 16384
) guest.microvm.volumes;
assert !lib.any (share: lib.hasPrefix "/data" share.source) guest.microvm.shares;
pkgs.testers.runNixOSTest {
  name = "paperless";
  nodes.machine = {
    imports = [
      ../modules/nixos/lucy-services.nix
      ../modules/nixos/paperless.nix
    ];
    virtualisation.memorySize = 2304;
    virtualisation.cores = 2;
    environment.systemPackages = [ pkgs.curl ];
    lucy.services.paperless = {
      enable = true;
      dataDir = "/data/paperless";
    };
    time.timeZone = "Europe/Berlin";
    services.paperless = {
      inherit (guest.services.paperless) domain settings;
    };
    systemd.services.paperless-admin-setup = {
      inherit (guest.systemd.services.paperless-admin-setup)
        script
        wantedBy
        requires
        after
        before
        requiredBy
        ;
      path = [ guest.services.paperless.manage ];
      serviceConfig = {
        inherit (guest.systemd.services.paperless-admin-setup.serviceConfig)
          Type
          RemainAfterExit
          User
          Group
          UMask
          ;
      };
    };
    system.stateVersion = "25.11";
  };
  testScript = ''
    import json
    from datetime import timedelta

    machine.start()

    def wait_for_paperless():
        for unit in ["redis-paperless", "paperless-scheduler", "paperless-admin-setup",
                     "paperless-task-queue", "paperless-consumer", "paperless-web"]:
            machine.wait_for_unit(unit + ".service")
        machine.wait_for_open_port(28981)
        machine.wait_until_succeeds(
            "curl -fsS -H 'Host: paperless.home.arpa' -H 'Remote-User: lucy' "
            "http://127.0.0.1:28981/api/documents/ >/dev/null"
        )

    api = ("curl -fsS -H 'Host: paperless.home.arpa' -H 'Remote-User: lucy' "
           "http://127.0.0.1:28981")
    natasha_api = ("curl -fsS -H 'Host: paperless.home.arpa' -H 'Remote-User: natasha' "
                   "http://127.0.0.1:28981")
    wait_for_paperless()

    with subtest("authentication is required and SSO administrator is usable"):
        machine.succeed(
            "curl -sS -o /dev/null -w '%{http_code}' -H 'Host: paperless.home.arpa' "
            "http://127.0.0.1:28981/api/documents/ | grep -Ex '401|403'"
        )
        machine.succeed(
            "paperless-manage shell -c 'from django.contrib.auth import get_user_model; "
            'u = get_user_model().objects.get(username="lucy"); '
            "assert u.is_superuser and not u.has_usable_password()'"
        )
        assert json.loads(machine.succeed(api + "/api/documents/"))["count"] == 0
        machine.succeed(api + "/ | grep -i paperless")

    with subtest("existing second SSO administrator receives Paperless permissions"):
        machine.succeed(
            "paperless-manage shell -c 'from django.contrib.auth import get_user_model; "
            'get_user_model().objects.filter(username="natasha").update('
            'is_staff=False, is_superuser=False, password="", '
            "first_name=\"Existing SSO account\")'"
        )
        machine.succeed(
            "curl -sS -o /dev/null -w '%{http_code}' -H 'Host: paperless.home.arpa' "
            "-H 'Remote-User: natasha' http://127.0.0.1:28981/api/ui_settings/ | grep -Fx 403"
        )
        machine.succeed("systemctl restart paperless-admin-setup.service")
        wait_for_paperless()
        machine.succeed(
            "paperless-manage shell -c 'from django.contrib.auth import get_user_model; "
            'u = get_user_model().objects.get(username="natasha"); '
            'assert u.is_active and u.is_staff and u.is_superuser; '
            'assert u.first_name == "Existing SSO account"; '
            "assert not u.has_usable_password()'"
        )
        for endpoint in ["/api/ui_settings/", "/api/saved_views/", "/api/documents/"]:
            machine.succeed(natasha_api + endpoint)

    with subtest("ordinary remote identities do not gain administrator permissions"):
        machine.succeed(
            "curl -sS -o /dev/null -w '%{http_code}' -H 'Host: paperless.home.arpa' "
            "-H 'Remote-User: ordinary' http://127.0.0.1:28981/api/ui_settings/ | grep -Fx 403"
        )
        machine.succeed(
            "paperless-manage shell -c 'from django.contrib.auth import get_user_model; "
            'u = get_user_model().objects.get(username="ordinary"); '
            "assert not u.is_staff and not u.is_superuser'"
        )

    with subtest("consume directory performs real OCR and stores the original"):
        machine.succeed("${imagePython}/bin/python3 ${scan}")
        machine.wait_until_succeeds(
            api + "/api/documents/ | grep -i 'regression invoice'",
            timeout=timedelta(minutes=3),
        )
        docs = json.loads(machine.succeed(api + "/api/documents/"))
        assert docs["count"] == 1
        assert "123" in docs["results"][0]["content"]
        machine.succeed("test -n \"$(find /data/paperless/media/documents/originals -type f -print -quit)\"")
        machine.succeed("test ! -e /data/paperless/consume/regression.png")
        machine.succeed("sha256sum /data/paperless/nixos-paperless-secret-key.env > /root/paperless-key.sha256")

    with subtest("documents, signing key and SSO administrator survive reboot"):
        machine.shutdown()
        machine.start()
        wait_for_paperless()
        docs = json.loads(machine.succeed(api + "/api/documents/"))
        assert docs["count"] == 1
        assert "123" in docs["results"][0]["content"]
        machine.succeed(natasha_api + "/api/ui_settings/")
        assert json.loads(machine.succeed(natasha_api + "/api/documents/"))["count"] == 1
        machine.succeed("sha256sum -c /root/paperless-key.sha256")
        machine.succeed("test -z \"$(systemctl --failed --no-legend)\"")
  '';
}
