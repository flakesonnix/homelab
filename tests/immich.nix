{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.media.config.config;
  certs = import ../lib/certs.nix;
  proxy = host.services.caddy.virtualHosts."https://immich.home.arpa".extraConfig;
  imagePython = pkgs.python3.withPackages (ps: [ ps.pillow ]);
  photo = pkgs.runCommand "immich-test-photo.jpg" { } ''
    ${imagePython}/bin/python3 - "$out" <<'PY'
    import sys
    from PIL import Image
    Image.new("RGB", (64, 64), (80, 120, 160)).save(sys.argv[1], format="JPEG")
    PY
  '';
in
assert host.microvm.vms.media.autostart;
assert guest.services.immich.enable;
assert guest.services.immich.machine-learning.enable;
assert guest.services.immich.mediaLocation == "/data/immich/media";
assert
  guest.services.immich.machine-learning.environment.MACHINE_LEARNING_CACHE_FOLDER
  == "/data/immich/cache";
assert guest.services.postgresql.dataDir == "/data/immich/postgres";
assert !guest.services.postgresql.enableTCPIP;
assert guest.services.immich.database.host == "/run/postgresql";
assert guest.services.immich.secretsFile == null;
assert guest.services.redis.servers.immich.port == 0;
assert guest.services.redis.servers.immich.appendOnly;
assert guest.services.redis.servers.immich.settings.dir == "/data/immich/redis";
assert guest.services.immich.settings.passwordLogin.enabled;
assert !guest.services.immich.settings.oauth.enabled;
assert !(guest.systemd.services ? immich);
assert lib.hasInfix "ldap-web-only" guest.networking.firewall.extraCommands;
assert !lib.elem 443 guest.networking.firewall.allowedTCPPorts;
assert lib.elem 2283 guest.networking.firewall.allowedTCPPorts;
assert lib.any (
  volume:
  volume.image == "immich-local-data.img"
  && volume.mountPoint == "/data/immich"
  && volume.size == 65536
) guest.microvm.volumes;
assert
  !lib.any (
    share: lib.hasPrefix "/data" share.source || lib.hasPrefix "/run/secrets" share.source
  ) guest.microvm.shares;
assert !(host.systemd.services."microvm@media".unitConfig ? ConditionPathIsMountPoint);
assert lib.any (
  record: lib.hasPrefix "immich.home.arpa,immich,10.8.0.1," record
) host.services.dnsmasq.settings.host-record;
assert lib.elem "immich.home.arpa" host.microvm.vms.dns.config.config.networking.hosts."10.8.0.1";
assert !lib.hasInfix "forward_auth" proxy;
assert lib.hasInfix "remote_ip 127.0.0.1 ::1 10.8.0.0/24 fd00:cafe:1::/64" proxy;
assert
  host.services.uptime-kuma-sync.monitors.immich.target == "https://immich.home.arpa/api/server/ping";
assert lib.elem "microvm-virtiofsd@media.service" host.systemd.services.media-host-keys.requiredBy;
pkgs.testers.runNixOSTest {
  name = "immich";
  nodes.machine = {
    imports = [
      ../modules/nixos/lucy-services.nix
      ../modules/nixos/immich.nix
      (import ../hosts/mireo/ldap-web-guard.nix [ 2283 ])
    ];
    virtualisation = {
      memorySize = 4096;
      cores = 4;
      emptyDiskImages = [ 4096 ];
    };
    fileSystems."/data/immich" = {
      device = "/dev/vdb";
      fsType = "ext4";
      autoFormat = true;
    };
    networking.interfaces.lo.ipv4.addresses = [
      {
        address = "10.8.0.21";
        prefixLength = 32;
      }
    ];
    networking.hosts."127.0.0.1" = [ "immich.home.arpa" ];
    networking.firewall.allowedTCPPorts = [
      80
      443
      2283
    ];
    environment.systemPackages = [ pkgs.curl ];
    lucy.services.immich.enable = true;
    # Start the real ML service, but never download models in the sandbox.
    services.immich.settings.machineLearning.enabled = false;
    services.caddy = {
      enable = true;
      # Unlike production's pre-issued wildcard, this fixture needs issuance.
      globalConfig = "auto_https disable_redirects";
      virtualHosts = {
        "http://immich.home.arpa" = host.services.caddy.virtualHosts."http://immich.home.arpa";
        "https://immich.home.arpa".extraConfig =
          lib.replaceStrings [ "tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}" ] [ "tls internal" ]
            proxy;
      };
    };
    system.stateVersion = "25.11";
  };
  nodes.outsider = {
    virtualisation.memorySize = 512;
    environment.systemPackages = [ pkgs.curl ];
    system.stateVersion = "25.11";
  };
  testScript = ''
    import json
    import shlex
    from datetime import timedelta

    machine.start()
    api = "curl -kfSs https://immich.home.arpa/api"

    def wait_for_immich():
        for unit in ["postgresql", "postgresql-setup", "redis-immich",
                     "immich-server", "immich-machine-learning", "caddy"]:
            machine.wait_for_unit(unit + ".service")
        machine.wait_until_succeeds(api + "/server/ping | grep pong", timeout=timedelta(minutes=3))
        machine.wait_until_succeeds("curl -fsS http://localhost:3003/ping | grep pong")

    def login():
        return json.loads(machine.succeed(
            api + "/auth/login --json " + shlex.quote(json.dumps({
                "email": "fixture@example.com", "password": "fixture-password",
            }))
        ))["accessToken"]

    wait_for_immich()
    with subtest("HTTPS redirects and authentication are usable by native clients"):
        machine.succeed("curl -sSI http://immich.home.arpa/ | grep -F 'Location: https://immich.home.arpa/'")
        machine.succeed("curl -kfSs https://immich.home.arpa/ | grep -i immich")
        machine.succeed(
            api + "/auth/admin-sign-up --json " + shlex.quote(json.dumps({
                "email": "fixture@example.com", "name": "Fixture", "password": "fixture-password",
            }))
        )
        token = login()
        auth = f"curl -kfSs -H 'Cookie: immich_access_token={token}' https://immich.home.arpa/api"
        machine.succeed("curl -ksS -o /dev/null -w '%{http_code}' https://immich.home.arpa/api/users/me | grep -Fx 401")
        machine.succeed(auth + "/users/me | grep fixture@example.com")

    with subtest("upload a photo and generate its thumbnail through the production proxy"):
        uploaded = json.loads(machine.succeed(
            auth + "/assets"
            + " -F deviceAssetId=fixture-photo -F deviceId=fixture"
            + " -F fileCreatedAt=2026-12-04T12:00:00.000Z -F fileModifiedAt=2026-12-04T12:00:00.000Z"
            + " -F 'assetData=@${photo};filename=fixture.jpg;type=image/jpeg'"
        ))
        asset_id = uploaded["id"]
        machine.wait_until_succeeds(
            auth + f"/assets/{asset_id}/thumbnail -o /dev/null",
            timeout=timedelta(minutes=3),
        )
        machine.succeed(auth + f"/assets/{asset_id}/original -o /root/uploaded.jpg")
        machine.succeed("cmp /root/uploaded.jpg ${photo}")
        machine.succeed("test -s /data/immich/postgres/PG_VERSION")
        machine.succeed("test -d /data/immich/redis/appendonlydir")
        machine.succeed("stat -c '%a %U' /data/immich/media | grep -Fx '700 immich'")

    with subtest("accounts, originals and thumbnails survive a guest reboot"):
        machine.shutdown()
        machine.start()
        wait_for_immich()
        token = login()
        auth = f"curl -kfSs -H 'Cookie: immich_access_token={token}' https://immich.home.arpa/api"
        machine.succeed(auth + f"/assets/{asset_id}/original -o /root/restored.jpg")
        machine.succeed("cmp /root/restored.jpg ${photo}")
        machine.succeed(auth + f"/assets/{asset_id}/thumbnail -o /dev/null")
        machine.succeed("test -z \"$(systemctl --failed --no-legend)\"")

    with subtest("non-LAN sources cannot bypass HTTPS restrictions or access the backend"):
        outsider.start()
        outsider.wait_for_unit("multi-user.target")
        outsider.succeed(
            "curl -ksS --connect-to immich.home.arpa:443:machine:443"
            " -H 'X-Forwarded-For: 10.8.0.100' -o /dev/null -w '%{http_code}'"
            " https://immich.home.arpa/api/server/ping | grep -Fx 403"
        )
        outsider.fail("curl -fsS --connect-timeout 3 http://machine:2283/api/server/ping")
  '';
}
