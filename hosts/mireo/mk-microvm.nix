# Builds a microvm.nix host module from a declarative VM spec.
#
# The spec is checked against a typed submodule (vmSpecType): unknown or
# ill-typed fields abort evaluation instead of being silently ignored.
# Volume entries with `user`/`group` also generate a matching tmpfiles
# ownership rule; `config` is extra VM NixOS config (imports are appended).
spec:
{ inputs, lib, ... }:
let
  inherit (lib) mkOption types;
  inherit (import (inputs.nixweave.outPath + "/lib/types.nix") { inherit lib; }) checked ipv4;

  volumeType = types.submodule {
    options = {
      image = mkOption { type = types.str; };
      mountPoint = mkOption { type = types.path; };
      size = mkOption { type = types.ints.positive; };
      user = mkOption {
        type = types.nullOr types.str;
        default = null;
      };
      group = mkOption {
        type = types.nullOr types.str;
        default = null;
      };
    };
  };

  vmSpecType = types.submodule {
    options = {
      autostart = mkOption {
        type = types.bool;
        default = true;
        description = "Start the guest with the host (sleep-mode guests set false).";
      };
      name = mkOption { type = types.nonEmptyStr; };
      ip = mkOption { type = ipv4; };
      mem = mkOption { type = types.ints.positive; };
      vcpu = mkOption { type = types.ints.positive; };
      tcpPorts = mkOption {
        type = types.listOf types.port;
        default = [ ];
      };
      udpPorts = mkOption {
        type = types.listOf types.port;
        default = [ ];
      };
      volumes = mkOption {
        type = types.listOf volumeType;
        default = [ ];
      };
      tmpfiles = mkOption {
        type = types.listOf types.str;
        default = [ ];
      };
      extraDns = mkOption {
        type = types.listOf types.str;
        default = [ ];
      };
      interfaceId = mkOption {
        # Linux IFNAMSIZ is 15 chars; the default "vm-<name>" silently
        # exceeds it for names >12 chars, so bound it in the type.
        type = types.nullOr (types.strMatching "^[A-Za-z0-9@_.-]{1,15}$");
        default = null;
      };
      shares = mkOption {
        type = types.listOf (
          types.submodule {
            options = {
              tag = mkOption { type = types.nonEmptyStr; };
              source = mkOption { type = types.nonEmptyStr; };
              mountPoint = mkOption { type = types.nonEmptyStr; };
              readOnly = mkOption {
                type = types.bool;
                default = true;
              };
              proto = mkOption {
                type = types.enum [
                  "virtiofs"
                  "9p"
                ];
                default = "virtiofs";
              };
            };
          }
        );
        default = [ ];
        description = "Host directories shared into the guest (auto-mounted by microvm.nix at mountPoint).";
      };
      config = mkOption {
        type = types.attrs;
        default = { };
      };
    };
  };

  s = checked vmSpecType spec;
  specConfig = s.config;
  inherit (s) extraDns volumes;
  # Cross-field check the submodule type cannot express: the generated
  # tmpfiles rule interpolates ${user} ${group} together, so exactly one
  # set used to crash eval with an opaque null error (group alone was
  # silently ignored).
  checkedVolumes = map (
    v:
    if (v.user == null) != (v.group == null) then
      throw "microvm '${s.name}' volume ${v.image}: user and group must both be set or both null"
    else
      v
  ) volumes;
  baseConfig = {
    # Guests import each service's impl file (which declares its
    # lucy.services.* options) via their spec config imports.
    imports = [
      (import ./microvm-base.nix {
        inherit (s) ip name;
        interfaceId = if s.interfaceId == null then "vm-${s.name}" else s.interfaceId;
        inherit (s) extraDns;
      })
    ];
    networking.hostName = s.name;
    networking.firewall.allowedTCPPorts = s.tcpPorts;
    networking.firewall.allowedUDPPorts = s.udpPorts;
    microvm.mem = s.mem;
    microvm.vcpu = s.vcpu;
    # Merges (not replaces) microvm-base.nix's ro-store share: module
    # lists concatenate across imports.
    microvm.shares = s.shares;
    microvm.volumes = map (
      v:
      lib.removeAttrs v [
        "user"
        "group"
      ]
    ) checkedVolumes;
    systemd.tmpfiles.rules =
      s.tmpfiles
      ++ lib.concatLists (
        map (
          v:
          lib.optionals (v.user != null) [
            "d ${v.mountPoint} 0750 ${v.user} ${v.group} - -"
          ]
        ) checkedVolumes
      );
  };
in
{
  # autostart list is derived by microvm.nix from vms.<name>.autostart
  # Deep merge so spec `config` can extend nested base keys (e.g. adding
  # systemd.services.* must not drop base systemd.tmpfiles.rules).
  # CAUTION: recursiveUpdate REPLACES list leaves — a spec must not set
  # base list-valued keys (networking.firewall.allowed*TCPPorts,
  # systemd.tmpfiles.rules, microvm.shares) or they silently lose the
  # base entries. Known safe overlaps today: users.*/services.* (attrsets,
  # merged), dns guest's systemd.network (module-system merge).
  # `imports` still concatenates explicitly (lists would replace).
  microvm.vms.${s.name} = {
    inherit (s) autostart;
    config =
      lib.recursiveUpdate (
        baseConfig
        // {
          _module.args.inputs = inputs;
          _module.args.vmIps = import ./vm-ips.nix;
        }
      ) specConfig
      // lib.optionalAttrs (specConfig ? imports) {
        imports = baseConfig.imports ++ specConfig.imports;
      };
  };
}
