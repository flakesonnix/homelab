{
  pkgs,
  lib,
  self,
  nixhearth,
  ...
}:
let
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
in
{
  wiki-content = pkgs.runCommand "wiki-content" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    python ${../scripts/check-wiki.py} ${../.}
    python ${../.}/tests/test_wiki_content.py
    touch "$out"
  '';
  minecraft-idle-unit =
    pkgs.runCommand "minecraft-idle-unit"
      {
        nativeBuildInputs = [ pkgs.python3 ];
      }
      ''
        export PYTHONDONTWRITEBYTECODE=1
        python ${./test_minecraft_idle.py} ${../scripts/minecraft-idle.py}
        touch "$out"
      '';
  meow-unit =
    pkgs.runCommand "meow-unit"
      {
        nativeBuildInputs = [ pkgs.python3 ];
      }
      ''
        export PYTHONDONTWRITEBYTECODE=1
        python ${./test_meow.py} ${../pkgs/meow/meow.py}
        touch "$out"
      '';
  musicbox-unit =
    pkgs.runCommand "musicbox-unit"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.nodejs
        ];
      }
      ''
        export PYTHONDONTWRITEBYTECODE=1
        python ${./test_musicbox.py} ${../scripts/musicbox.py}
        node ${./test_musicbox_ui.js} ${../scripts/musicbox.html}
        node ${./test_musicbox_live_ui.js} ${../scripts/musicbox-live.html}
        touch "$out"
      '';
  # Originally the kuma snippet inside buildersUnit (tests/default.nix:1336-1338);
  # standalone here using the verbatim helpers above.
  kuma-status-page-test = pkgs.runCommand "kuma-status-page-test" { } ''
    echo "=== kuma status page sync (api2, native v2) ==="
    ${kumaSyncPy}/bin/python3 ${kumaStatusPageTest} ${kumaSyncSrc}
    echo "  OK: grouped save with theme/tags/footer, dry-run clean"
    touch "$out"
  '';
}
