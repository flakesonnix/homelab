{
  pkgs,
  ...
}:
let
  consumers = [
    "nfs-server"
    "nfs-mountd"
    "microvm@data-vm"
    "microvm-virtiofsd@data-vm"
  ];
in
pkgs.testers.runNixOSTest {
  name = "mireo-optional-data";

  nodes.machine = { lib, ... }: {
    # QEMU normally discards host filesystems; retain the module's /data policy.
    imports = [
      (
        {
          config,
          lib,
          ...
        }:
        let
          dataModule = import ../hosts/mireo/optional-data.nix { inherit config lib pkgs; };
        in
        # /data is currently disabled in optional-data.nix (offline disk), so
        # the module may not define fileSystems at all.
        dataModule // { fileSystems = lib.mkVMOverride (dataModule.fileSystems or { }); }
      )
    ];

    # Only the evaluated share metadata is needed; no production VM builds.
    options.microvm.vms = lib.mkOption {
      type = lib.types.attrs;
      default = { };
    };
    config = {
      microvm.vms = {
        "data-vm".config.config.microvm.shares = [ { source = "/data/DataVm"; } ];
        unrelated.config.config.microvm.shares = [ { source = "/database"; } ];
      };
      fileSystems = lib.mkVMOverride {
        "/data" = {
          device = "/dev/disk/by-label/missing-data";
          fsType = "ext4";
          options = [
            "defaults"
            "nofail"
            "x-systemd.device-timeout=10s"
          ];
        };
      };
      services.openssh.enable = true;
      services.dnsmasq = {
        enable = true;
        resolveLocalQueries = false;
        settings = {
          interface = "eth1";
          bind-interfaces = true;
          no-resolv = true;
          host-record = "mireo.test,192.168.1.1";
          dhcp-range = "192.168.1.100,192.168.1.200,255.255.255.0,1h";
        };
      };
      environment.systemPackages = [
        pkgs.dig
        pkgs.curl
      ];

      systemd.tmpfiles.rules = [
        "d /data/pxe 0755 root root - -"
        "d /data/fax/inbox 0755 root root - -"
        "d /var/lib/optional-data-test 0755 root root - -"
      ];
      systemd.tmpfiles.settings."10-microvm"."/data/DataVm".d = {
        mode = "0755";
        user = "root";
        group = "root";
      };

      systemd.services =
        lib.genAttrs consumers (name: {
          wantedBy = [ "multi-user.target" ];
          serviceConfig.Type = "simple";
          script = ''
            set -eu
            test -d /data/pxe -a -d /data/fax/inbox -a -d /data/DataVm
            mkdir -p /data/writers
            touch /data/writers/${lib.escapeShellArg name}
            exec ${pkgs.coreutils}/bin/sleep infinity
          '';
        })
        // {
          "microvm@unrelated" = {
            wantedBy = [ "multi-user.target" ];
            serviceConfig.ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
          };
        };

      specialisation.data-activation.configuration.systemd.services =
        lib.genAttrs ([ "mireo-data-setup" ] ++ consumers)
          (_: {
            restartTriggers = [ "optional-data-activation-test" ];
          });
    };
  };

  testScript = ''
    import json

    consumers = json.loads('${builtins.toJSON consumers}')
    units = " ".join(name + ".service" for name in consumers)

    def assert_root_data_empty():
        machine.fail("mountpoint -q /data")
        machine.succeed("test ! -e /data || test -z \"$(find /data -mindepth 1 -print -quit)\"")

    def assert_consumers_stopped():
        for name in ["mireo-data-setup"] + consumers:
            machine.wait_until_succeeds(
                f'test "$(systemctl show -p ActiveState --value {name}.service)" = inactive'
            )

    start_all()
    with subtest("missing disk does not prevent boot or network services"):
        machine.wait_for_unit("multi-user.target", timeout=180)
        machine.wait_for_unit("dnsmasq.service")
        machine.wait_for_unit("sshd.service")
        machine.wait_for_open_port(22)
        machine.wait_for_unit("microvm@unrelated.service")
        machine.succeed("dig @127.0.0.1 mireo.test +short | grep -Fx 192.168.1.1")
        machine.succeed("ss -lun | grep -E ':67[[:space:]]'")
        machine.succeed("test -d /var/lib/optional-data-test")
        assert_consumers_stopped()
        assert_root_data_empty()

    with subtest("activation tmpfiles also leaves the underlying root untouched"):
        machine.succeed("systemctl start systemd-tmpfiles-resetup.service")
        assert_root_data_empty()

    with subtest("explicit starts skip missing storage without dependency failures"):
        for _ in range(2):
            machine.succeed(f"systemctl start mireo-data-setup.service {units}")
            assert_consumers_stopped()
            for name in ["mireo-data-setup"] + consumers:
                machine.succeed(
                    f'test "$(systemctl show -p ConditionResult --value {name}.service)" = no'
                )
        assert_root_data_empty()

    with subtest("configuration activation succeeds without the optional disk"):
        machine.succeed(
            "/run/current-system/specialisation/data-activation/bin/switch-to-configuration test"
        )
        assert_consumers_stopped()
        assert_root_data_empty()
        for name in ["dnsmasq", "sshd", "microvm@unrelated"]:
            machine.succeed(f"systemctl is-active --quiet {name}.service")

    with subtest("mounting data initializes it before any consumer writes"):
        # Replace only the missing disk in this fixture, retaining the real guards.
        machine.succeed(
            "printf '[Mount]\\nWhat=tmpfs\\nWhere=/data\\nType=tmpfs\\nOptions=mode=0755\\n' "
            "> /run/systemd/system/data.mount"
        )
        machine.succeed("systemctl daemon-reload")
        machine.succeed("systemctl reset-failed")
        machine.succeed("systemctl start data.mount")
        machine.succeed("mountpoint -q /data")
        machine.succeed(f"systemctl start {units}")
        machine.wait_for_unit("mireo-data-setup.service")
        for name in consumers:
            machine.wait_for_unit(name + ".service")
            machine.wait_until_succeeds(f"test -e /data/writers/{name}")
        machine.succeed("systemctl restart systemd-tmpfiles-resetup.service")

    with subtest("unmounting data stops consumers and never writes to root"):
        machine.succeed("systemctl stop data.mount")
        assert_consumers_stopped()
        assert_root_data_empty()
        machine.succeed("systemctl restart systemd-tmpfiles-resetup.service")
        assert_root_data_empty()
        for name in ["dnsmasq", "sshd", "microvm@unrelated"]:
            machine.succeed(f"systemctl is-active --quiet {name}.service")

    with subtest("external unmount also stops consumers without pulling data back in"):
        machine.succeed("systemctl start data.mount")
        machine.succeed(f"systemctl start {units}")
        for name in consumers:
            machine.wait_for_unit(name + ".service")
        machine.succeed("umount /data")
        assert_consumers_stopped()
        machine.succeed(f"systemctl start mireo-data-setup.service {units}")
        assert_consumers_stopped()
        assert_root_data_empty()

    with subtest("read-only storage skips setup and writers without write probes"):
        machine.succeed("systemctl start data.mount")
        machine.succeed("mount -o remount,ro /data")
        writers = ["mireo-data-setup", "nfs-server", "nfs-mountd"]
        for name in writers:
            machine.succeed(f"systemctl start {name}.service")
            machine.succeed(
                f'test "$(systemctl show -p ActiveState --value {name}.service)" = inactive'
            )
            machine.succeed(
                f'test "$(systemctl show -p Result --value {name}.service)" = exec-condition'
            )
        machine.succeed("test ! -e /data/pxe && test ! -e /data/writers")
        machine.succeed("test -z \"$(systemctl --failed --no-legend)\"")
        for name in ["dnsmasq", "sshd", "microvm@unrelated"]:
            machine.succeed(f"systemctl is-active --quiet {name}.service")
  '';
}
