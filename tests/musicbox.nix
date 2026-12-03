{
  pkgs,
  lib,
  self,
}:
let
  guest = self.nixosConfigurations.mireo.config.microvm.vms.musicbox.config.config;
in
pkgs.testers.runNixOSTest {
  name = "musicbox";
  nodes.machine = { ... }: {
    virtualisation.memorySize = guest.microvm.mem;
    services.music-assistant = {
      enable = true;
      inherit (guest.services.music-assistant) providers;
    };
    users.groups.music-assistant.gid = guest.users.groups.music-assistant.gid;
    users.users.music-assistant = {
      isSystemUser = true;
      group = "music-assistant";
      uid = guest.users.users.music-assistant.uid;
    };
    systemd.services.music-assistant.serviceConfig =
      guest.systemd.services.music-assistant.serviceConfig
      // {
        DynamicUser = lib.mkForce false;
      };
    systemd.services.ytmusic-pot = {
      wantedBy = [ "multi-user.target" ];
      inherit (guest.systemd.services.ytmusic-pot) serviceConfig;
    };
    services.squeezelite = {
      enable = true;
      name = "Behringer";
      # Exercise the actual player without needing a USB device in the test VM.
      extraArgs = "-s 127.0.0.1 -o null";
    };
    environment.systemPackages = [ pkgs.curl ];
  };
  testScript = ''
    machine.start(allow_reboot=True)
    machine.wait_for_unit("music-assistant.service")
    machine.wait_for_unit("ytmusic-pot.service")
    machine.wait_for_unit("squeezelite.service")
    machine.wait_for_open_port(8095)
    machine.wait_for_open_port(4416)
    machine.succeed("curl --fail http://127.0.0.1:8095/ > /dev/null")
    machine.succeed("curl --fail http://127.0.0.1:4416/ping")
    machine.succeed("test -d /var/lib/music-assistant")
    machine.succeed("install -o music-assistant -g music-assistant /dev/null /var/lib/music-assistant/ownership-test")
    machine.reboot()
    machine.wait_for_unit("music-assistant.service")
    machine.succeed("test $(stat -c %u:%g /var/lib/music-assistant/ownership-test) = 2200:2200")
  '';
}
