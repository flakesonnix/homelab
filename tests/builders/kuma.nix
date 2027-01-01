{
  pkgs,
  lib,
  self,
  nixhearth,
  ...
}:
let
  inherit (import ./_common.nix { inherit pkgs lib; }) nixosEval forceB;

  # ---- uptime-kuma-sync module unit tests (eval-time, no server) ----
  kumaEnabled = nixosEval [
    nixhearth.nixosModules.uptime-kuma-sync
    {
      services.uptime-kuma-sync = {
        enable = true;
        # Required (non-defaulted) values, as a consumer would set them.
        apiUrl = "http://10.8.0.9:3001";
        username = "lucy";
        defaultGroup = "Homelab";
        passwordFile = "/run/secrets/uptime-kuma/admin-password";
        statusPage = {
          enable = true;
          slug = "homelab";
          title = "Homelab Status";
          description = "Fixture status page";
          footerText = "Homelab";
        };
        monitors = {
          grafana = {
            type = "http";
            target = "http://10.8.0.2:3000/";
          };
          aptcache = {
            type = "port";
            # apt-cacher-ng runs on the mireo host (.1:3142) since the
            # .8 VM retired 2026-10-05.
            target = "10.8.0.1";
            port = 3142;
          };
        };
      };
    }
  ];
  kumaDisabled = nixosEval [ nixhearth.nixosModules.uptime-kuma-sync ];
  # Runtime test for the status-page sync: runs the real function against a
  # stubbed api2 client (v2 save is native in the lib — no more backport).
  kumaSyncPy = pkgs.python3.withPackages (ps: [
    (ps.callPackage (nixhearth.outPath + "/pkgs/uptime-kuma-api2") { })
  ]);
  kumaSyncSrc = pkgs.runCommand "uptime-kuma-sync-src" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    python3 - ${nixhearth.outPath + "/modules/nixos/uptime-kuma-sync.nix"} "$out" <<'PY'
    import pathlib
    import sys
    import textwrap

    lines = pathlib.Path(sys.argv[1]).read_text().splitlines(keepends=True)
    start = next(i for i, line in enumerate(lines) if line.strip() == "import argparse")
    end = next(i for i in range(start, len(lines)) if lines[i].strip() == "sys.exit(main())")
    pathlib.Path(sys.argv[2]).write_text(textwrap.dedent("".join(lines[start:end + 1])))
    PY
  '';
  kumaStatusPageTest = pkgs.writeText "kuma-status-page-test.py" ''
    import sys
    import uptime_kuma_api

    with open(sys.argv[1]) as f:
        src = f.read()
    g = {"__name__": "kuma_sync_test"}
    exec(compile(src, "uptime-kuma-sync.py", "exec"), g)

    from engineio.payload import Payload
    assert len(Payload(encoded_payload="\x1e".join(["4fixture"] * 32)).packets) == 32
    try:
        Payload(encoded_payload="\x1e".join(["4fixture"] * 1025))
    except ValueError:
        pass
    else:
        raise AssertionError("Kuma polling decoder must remain bounded")

    class FakeApi:
        def __init__(self):
            self.calls = []
            self.tag_ids = {}
            self.pages = [{"slug": "homelab", "id": 7}]
        def get_status_pages(self):
            return list(self.pages)
        def add_status_page(self, slug, title):
            self.calls.append(("addStatusPage", (slug, title)))
            self.pages.append({"slug": slug, "id": 7})
        def save_status_page(self, slug, **kwargs):
            self.calls.append(("saveStatusPage", (slug, kwargs)))
        def delete_status_page(self, slug):
            self.calls.append(("deleteStatusPage", (slug,)))
        def get_tags(self):
            return [{"id": i, "name": n} for n, i in self.tag_ids.items()]
        def add_tag(self, **kwargs):
            self.calls.append(("addTag", (kwargs,)))
            self.tag_ids[kwargs["name"]] = 100 + len(self.tag_ids)
            return {"id": self.tag_ids[kwargs["name"]],
                    "name": kwargs["name"]}
        def add_monitor_tag(self, tag_id, monitor_id, value=""):
            self.calls.append(("addMonitorTag", (tag_id, monitor_id, value)))
            return {"msg": "Added Successfully."}

    page = {"slug": "homelab", "title": "Homelab Status",
            "description": "d", "theme": "dark", "showTags": True,
            "footerText": "Homelab", "monitors": ["a", "b", "ghost"]}
    live = {"a": 10, "b": 20}
    existing = {"a": {"tags": []}, "b": {"tags": []}}
    desired = {"a": {"group": "Remote", "target": "10.8.0.9",
                     "tags": {"role": "metrics"}},
               "b": {"group": "Platform", "target": "http://10.8.0.2:3000/"}}

    api = FakeApi()
    g["sync_status_page"](api, page, live, desired, False)
    saved = [c for c in api.calls if c[0] == "saveStatusPage"]
    assert len(saved) == 1, f"expected one save, got: {api.calls}"
    slug_, kw = saved[0][1]
    assert slug_ == "homelab" and kw["id"] == 7, kw
    assert kw["title"] == "Homelab Status" and kw["published"] is True, kw
    assert kw["theme"] == "dark" and kw["showTags"] is True, kw
    assert kw["footerText"] == "Homelab", kw
    assert kw["publicGroupList"] == [
        {"name": "Platform", "weight": 1, "monitorList": [{"id": 20}]},
        {"name": "Remote", "weight": 2, "monitorList": [{"id": 10}]},
    ], kw["publicGroupList"]
    g["sync_monitor_tags"](api, desired, live, existing, False)
    assert api.tag_ids == {"target": 100, "role": 101}, api.tag_ids
    assigned = {(c[1][0], c[1][1], c[1][2]) for c in api.calls
                if c[0] == "addMonitorTag"}
    assert assigned == {(100, 10, "10.8.0.9"), (101, 10, "metrics"),
                        (100, 20, "http://10.8.0.2:3000/")}, assigned

    dry = FakeApi()
    g["sync_status_page"](dry, page, live, desired, True)
    assert not [c for c in dry.calls if c[0] == "saveStatusPage"], dry.calls
    g["sync_monitor_tags"](dry, desired, live, existing, True)
    assert not [c for c in dry.calls if c[0] in ("addTag", "addMonitorTag")], dry.calls
    print("kuma status page sync (api2): OK")
  '';
  checkKuma =
    forceB (kumaDisabled.services.uptime-kuma-sync.enable == false) "kuma: must be disabled by default"
    && forceB (
      kumaEnabled.systemd.services.uptime-kuma-sync.serviceConfig.Type == "oneshot"
    ) "kuma: sync service is oneshot"
    && forceB (
      kumaEnabled.systemd.timers.uptime-kuma-sync.timerConfig.OnCalendar == "daily"
    ) "kuma: daily convergence timer"
    && forceB (
      kumaEnabled.systemd.timers.uptime-kuma-sync.timerConfig.OnBootSec == "10m"
    ) "kuma: boot-delayed convergence (no switch-time race)"
    && forceB (
      kumaEnabled.systemd.services.uptime-kuma-sync.wantedBy == [ ]
    ) "kuma: sync never blocks switch/rollback (timer-driven only)"
    && forceB (lib.hasInfix "http://10.8.0.9:3001" kumaEnabled.systemd.services.uptime-kuma-sync.script) "kuma: script targets the API"
    && forceB (lib.hasInfix "uptime-kuma-monitors.json" kumaEnabled.systemd.services.uptime-kuma-sync.script) "kuma: monitor data wired into service"
    && forceB (lib.hasInfix "--status-page" kumaEnabled.systemd.services.uptime-kuma-sync.script) "kuma: status page wired into service"
    && forceB (
      kumaEnabled.services.uptime-kuma-sync.monitors.grafana.group == "Homelab"
    ) "kuma: monitor group falls back to defaultGroup"
    && forceB (
      kumaEnabled.services.uptime-kuma-sync.monitors.grafana.tags == { }
    ) "kuma: monitor tags default to empty"
    && forceB (
      kumaEnabled.systemd.services.uptime-kuma-sync.serviceConfig.Restart == "on-failure"
    ) "kuma: retries transient login flakes"
    && forceB (
      kumaEnabled.systemd.services.uptime-kuma-sync.unitConfig.StartLimitBurst == 3
    ) "kuma: bounded retries, no infinite loop";
in
{
  inherit
    kumaEnabled
    kumaDisabled
    kumaSyncPy
    kumaSyncSrc
    kumaStatusPageTest
    checkKuma
    ;
}
