{
  pkgs,
  self,
  ...
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.musicbox.config.config;
  createTone = pkgs.writeText "musicbox-create-tone.py" ''
    import wave
    with wave.open('/run/musicbox/tone.wav', 'wb') as tone:
        tone.setparams((1, 2, 8000, 0, 'NONE', 'not compressed'))
        tone.writeframes(b'\0\0' * 8000 * 20)
  '';
  fakeYtdlp = pkgs.writeShellScriptBin "yt-dlp" ''
    touch /run/musicbox/extractor-called
    printf '%s\n' '{"id":"test","title":"Test tone","url":"http://127.0.0.1:8123/tone.wav","ext":"wav","protocol":"http"}'
  '';
in
pkgs.testers.runNixOSTest {
  name = "musicbox";
  nodes.machine = { lib, ... }: {
    imports = [ (import ../hosts/mireo/musicbox-service.nix { audioArgs = [ "--ao=null" ]; }) ];
    virtualisation.memorySize = guest.microvm.mem;
    environment.systemPackages = [ pkgs.curl ];
    systemd.services.musicbox-player.path = lib.mkBefore [ fakeYtdlp ];
    # The QEMU tablet stands in for the Behringer. Reuse the production
    # trigger, targeting the tablet's IDs to exercise stale USB permissions.
    services.udev.extraRules = ''
      SUBSYSTEM=="usb", ATTR{idVendor}=="0627", ATTR{idProduct}=="0001", GROUP="kvm", MODE="0660"
    '';
    systemd.services.musicbox-usb-permissions.serviceConfig =
      host.systemd.services.musicbox-usb-permissions.serviceConfig
      // {
        ExecStart =
          lib.replaceStrings [ "08bb" "2902" ] [ "0627" "0001" ]
            host.systemd.services.musicbox-usb-permissions.serviceConfig.ExecStart;
      };
    systemd.services.test-media = {
      wantedBy = [ "multi-user.target" ];
      after = [ "musicbox-player.service" ];
      serviceConfig = {
        User = "musicbox";
        ExecStart = "${pkgs.python3}/bin/python3 -m http.server 8123 --bind 127.0.0.1 --directory /run/musicbox";
      };
    };
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("musicbox-player.service")
    machine.wait_for_unit("musicbox-web.service")
    machine.wait_for_open_port(8095)
    machine.wait_for_open_port(8123)
    node = machine.succeed("udevadm trigger --verbose --dry-run --subsystem-match=usb --attr-match=idVendor=0627 --attr-match=idProduct=0001").strip()
    assert node, "QEMU USB tablet not found"
    device = "/dev/" + machine.succeed(f"udevadm info --query=name --path={node}").strip()
    for _ in range(2):
        machine.succeed(f"chown root:root {device}")
        machine.succeed(f"chmod 0664 {device}")
        machine.succeed("systemctl start musicbox-usb-permissions.service")
        machine.succeed(f"test \"$(stat -c '%U:%G %a' {device})\" = 'root:kvm 660'")
    machine.succeed("curl --fail http://127.0.0.1:8095/ | grep Musicbox")
    machine.wait_until_succeeds("test -S /run/musicbox/mpv.sock")
    machine.succeed("runuser -u musicbox -- ${pkgs.python3}/bin/python3 ${createTone}")
    machine.succeed("curl -fsS -X POST -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -d '{\"action\":\"play\",\"url\":\"https://youtu.be/example\"}' http://127.0.0.1:8095/api/control")
    machine.wait_until_succeeds("test -f /run/musicbox/extractor-called", timeout=30)
    machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8095/api/status | grep '\"idle\": false'", timeout=30)
    machine.succeed("curl -fsS -X POST -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -d '{\"action\":\"pause\"}' http://127.0.0.1:8095/api/control")
    machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8095/api/status | grep '\"paused\": true'", timeout=30)
    machine.succeed("runuser -u musicbox -- rm /run/musicbox/extractor-called")
    machine.succeed("curl -fsS -X POST -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -d '{\"action\":\"play\",\"url\":\"https://soundcloud.com/artist/track\"}' http://127.0.0.1:8095/api/control")
    machine.wait_until_succeeds("test -f /run/musicbox/extractor-called", timeout=30)
    machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8095/api/status | grep '\"idle\": false'", timeout=30)
    machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8095/api/status | grep '\"paused\": false'", timeout=30)
    machine.succeed("curl -fsS -X POST -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -d '{\"action\":\"volume\",\"value\":42}' http://127.0.0.1:8095/api/control")
    machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8095/api/status | grep '\"volume\": 42'", timeout=30)
    machine.succeed("test $(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' -d '{\"action\":\"stop\"}' http://127.0.0.1:8095/api/control) = 403")
    machine.succeed("test $(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -d '{\"action\":\"play\",\"url\":\"https://127.0.0.1/\"}' http://127.0.0.1:8095/api/control) = 400")
    machine.succeed("curl -fsS -X POST -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -d '{\"action\":\"stop\"}' http://127.0.0.1:8095/api/control")
    machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8095/api/status | grep '\"idle\": true'", timeout=30)
  '';
}
