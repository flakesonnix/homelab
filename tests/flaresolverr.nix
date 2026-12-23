{ pkgs, self }:
let
  guest = self.nixosConfigurations.mireo.config.microvm.vms.nixarr.config.config;
in
pkgs.testers.runNixOSTest {
  name = "nixarr-flaresolverr";
  # On slow builders (TCG emulation / heavy parallel load) boot plus
  # FlareSolverr's startup browser test alone took ~200s, before the
  # request.get under test launches a second browser. 240s killed the test
  # mid-fetch (exit 143) even though the startup test had passed.
  globalTimeout = 900;
  nodes.machine = { ... }: {
    imports = [
      "${self.inputs.nixarr.inputs.vpnconfinement}/modules/systemd.nix"
    ];
    virtualisation.memorySize = 2048;
    environment.systemPackages = [
      pkgs.curl
      pkgs.iproute2
    ];
    services.flaresolverr = {
      inherit (guest.services.flaresolverr)
        enable
        package
        port
        openFirewall
        ;
    };
    systemd.services.flaresolverr = {
      inherit (guest.systemd.services.flaresolverr) vpnConfinement;
      environment.HOST = guest.systemd.services.flaresolverr.environment.HOST;
    };
    # Offline fixture: exercise the real confinement and browser without a
    # Mullvad account, external websites, or production WireGuard credentials.
    environment.etc."netns/wg/resolv.conf".text = "nameserver 127.0.0.1\n";
    systemd.services.wg = {
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      path = [ pkgs.iproute2 ];
      script = ''
        ip netns add wg
        ip -n wg link set lo up
      '';
      preStop = "ip netns delete wg";
    };
    systemd.services.flaresolverr-test-page = {
      wantedBy = [ "multi-user.target" ];
      after = [ "wg.service" ];
      requires = [ "wg.service" ];
      serviceConfig = {
        NetworkNamespacePath = "/run/netns/wg";
        ExecStart = "${pkgs.python3}/bin/python3 -m http.server 8080 --bind 127.0.0.1 --directory ${pkgs.writeTextDir "index.html" "<html><body>flaresolverr-browser-ok</body></html>"}";
      };
    };
    system.stateVersion = "25.11";
  };
  testScript = ''
    import json

    machine.start()
    machine.wait_for_unit("flaresolverr.service")
    machine.wait_for_unit("flaresolverr-test-page.service")
    machine.wait_until_succeeds("ip netns exec wg curl -fsS http://127.0.0.1:8191/health")

    with subtest("the browser fetches pages inside Prowlarr's VPN namespace"):
        result = json.loads(machine.succeed(
            """ip netns exec wg curl --max-time 180 -fsS http://127.0.0.1:8191/v1 """
            """-H 'Content-Type: application/json' --data """
            """'{"cmd":"request.get","url":"http://127.0.0.1:8080/","maxTimeout":120000}'"""
        ))
        assert result["status"] == "ok", result
        assert "flaresolverr-browser-ok" in result["solution"]["response"]

    with subtest("the unauthenticated API stays off the guest's LAN"):
        machine.succeed("ip netns exec wg ss -lnt | grep '127.0.0.1:8191'")
        machine.fail("curl --max-time 3 -fsS http://127.0.0.1:8191/")
        machine.fail("ss -lnt | grep ':8191 '")
  '';
}
