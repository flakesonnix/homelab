# LDAP directory for the homelab (microVM on br0, lldap).
# Shared passwords/groups and POSIX identities for Linux clients.
# Base DN dc=home,dc=arpa matches home.arpa.
# Admin password via host sops (shared read-only into the guest — same
# pattern as voice passwordFiles, only the path enters the store).
# Users AND groups below are declarative (GraphQL seed, idempotent
# create/update + optional password set + group memberships; profile/group
# edits get overwritten on next boot). Only users with passwordFile have
# passwords managed from staged sops files (lldap/users/<id>); omitted or
# missing file = no password change, never a failure.
# Volume holds sqlite DB + auto-generated JWT secret. lldap runs
# DynamicUser upstream, which fails on a mounted volume (same exit 238
# trap as uptime-kuma) — static system user + forced off, like there.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  ip = (import ./vm-ips.nix).lldap;
  # Declarative users. email/displayName/firstName are LLDAP-visible;
  # Optional passwordFile is staged from host sops (see lldap-secrets-setup).
  # Omit it to manage the password only in LLDAP, without boot-time resets.
  # Only SOPS-managed passwords need a lldap/users/<id> secret.
  seedUsers = [
    {
      id = "mopidy";
      email = "mopidy@home.arpa";
      displayName = "Mopidy service";
      firstName = "Mopidy";
      lastName = "";
      passwordFile = "/run/lldap/users/mopidy";
    }
    {
      id = "lucy";
      email = "lucy@home.arpa";
      displayName = "Lucy";
      firstName = "Lucy";
      lastName = "";
      passwordFile = "/run/lldap/users/lucy";
    }
    {
      id = "natasha";
      email = "n@gelbetasse.org";
      displayName = "Natasha";
      firstName = "Natasha";
      lastName = "";
    }
    {
      id = "test";
      email = "test@home.arpa";
      displayName = "Test User";
      firstName = "Test";
      lastName = "User";
      passwordFile = "/run/lldap/users/test";
    }
    {
      id = "sssd-smolkitten";
      email = "sssd-smolkitten@home.arpa";
      displayName = "Smolkitten LDAP lookup";
      firstName = "Smolkitten";
      lastName = "";
      passwordFile = "/var/lib/lldap/linux/sssd-smolkitten-password";
    }
  ];
  # Shared LDAP groups: admins grants app administration; users grants
  # normal access. No OIDC sync or alternate identity provider.
  seedGroups = [
    "media"
    "admins"
    "users"
    "linux-users"
    "lldap_strict_readonly"
    "hydra_admin"
    "hydra_dev"
  ];
  seedMemberships = [
    {
      user = "mopidy";
      group = "media";
    }
    {
      user = "lucy";
      group = "admins";
    }
    {
      user = "lucy";
      group = "users";
    }
    {
      user = "natasha";
      group = "admins";
    }
    {
      user = "natasha";
      group = "users";
    }
    {
      user = "test";
      group = "users";
    }
    {
      user = "lucy";
      group = "linux-users";
    }
    {
      user = "natasha";
      group = "linux-users";
    }
    {
      user = "test";
      group = "linux-users";
    }
    {
      user = "sssd-smolkitten";
      group = "lldap_strict_readonly";
    }
    {
      user = "lucy";
      group = "hydra_admin";
    }
    {
      user = "lucy";
      group = "hydra_dev";
    }
  ];
  seedJson = pkgs.writeText "lldap-seed-users.json" (builtins.toJSON seedUsers);
  seedGroupsJson = pkgs.writeText "lldap-seed-groups.json" (builtins.toJSON seedGroups);
  seedMembershipsJson = pkgs.writeText "lldap-seed-memberships.json" (
    builtins.toJSON seedMemberships
  );
  posixJson = pkgs.writeText "lldap-posix.json" (
    builtins.toJSON {
      # Persistent IDs: never renumber after a client has created files.
      users = {
        lucy = 20001;
        natasha = 20002;
        test = 20003;
      };
      group = {
        name = "linux-users";
        gid = 20000;
      };
    }
  );
in
{
  sops.templates."lldap/mopidy-password".content = config.sops.placeholder."mopidy/jellyfin-password";

  # QEMU being active does not mean the LDAP listener inside the guest is
  # ready. During a deploy both units can restart, and Authelia's initial LDAP
  # timeout would fail the activation before the guest finishes booting.
  systemd.services.authelia-ldap = {
    wants = [ "microvm@lldap.service" ];
    after = [ "microvm@lldap.service" ];
    preStart = ''
      for attempt in {1..30}; do
        if ${pkgs.netcat-openbsd}/bin/nc -z -w 1 ${ip} 3890; then
          exit 0
        fi
        sleep 1
      done
      echo "LLDAP did not start listening on ${ip}:3890" >&2
      exit 1
    '';
  };

  imports = [
    (import ./mk-microvm.nix {
      name = "lldap";
      inherit ip;
      mem = 384; # RAM audit 3 kept 384: boot-time python/graphql seed + openssl keygen peaks; auth backbone for the whole host
      vcpu = 1;
      tcpPorts = [
        22
        3890
        6360
        17170
      ];
      volumes = [
        {
          image = "lldap-data.img";
          mountPoint = "/var/lib/lldap";
          size = 512;
          user = "lldap";
          group = "lldap";
        }
      ];
      shares = [
        {
          tag = "lldap-rendered";
          source = "/run/secrets/rendered/lldap";
          mountPoint = "/run/secrets/lldap-rendered";
          readOnly = true;
        }
        {
          tag = "lldap-secrets";
          source = "/run/secrets/lldap";
          mountPoint = "/run/secrets/lldap";
          readOnly = true;
        }
      ];
      config = {
        imports = [ (import ./ldap-web-guard.nix [ 17170 ]) ];
        users.users.lldap = {
          isSystemUser = true;
          group = "lldap";
        };
        users.groups.lldap = { };
        systemd.services.lldap.serviceConfig = {
          DynamicUser = lib.mkForce false;
          User = "lldap";
        };
        # Stage ALL host-shared secrets into guest tmpfs (admin password
        # plus per-user files): direct reads from the virtiofs share fail
        # inside lldap with EOPNOTSUPP (seen 2026-09-17), plain tools like
        # cat work — quirk class avoided entirely by staging before start.
        systemd.services.lldap-secrets-setup = {
          description = "Stage LLDAP secrets from virtiofs share into tmpfs";
          before = [ "lldap.service" ];
          requiredBy = [ "lldap.service" ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            set -eu
            mkdir -p /run/lldap
            cd /run/secrets/lldap
            find . -type f -print0 | while IFS= read -r -d "" f; do
              install -D -o lldap -g lldap -m0400 "$f" "/run/lldap/$f"
            done
            install -D -o lldap -g lldap -m0400 /run/secrets/lldap-rendered/mopidy-password \
              /run/lldap/users/mopidy
          '';
        };
        services.lldap = {
          enable = true;
          silenceForceUserPassResetWarning = true;
          settings = {
            ldap_base_dn = "dc=home,dc=arpa";
            ldap_user_dn = "admin";
            ldap_user_email = "admin@home.arpa";
            ldap_user_pass_file = "/run/lldap/admin-password";
            force_ldap_user_pass_reset = false;
            http_url = "https://lldap.home.arpa";
            ldaps_options = {
              enabled = true;
              port = 6360;
              cert_file = "/var/lib/lldap/linux/ldaps.crt";
              key_file = "/var/lib/lldap/linux/ldaps.key";
            };
          };
        };
        # A dedicated pinned certificate avoids distributing the shared wildcard
        # private key. Copy only ldaps.crt to each client's SSSD trust bundle.
        systemd.services.lldap-linux-setup = {
          description = "Create persistent LDAPS certificate and read-only client credential";
          before = [
            "lldap.service"
            "lldap-seed.service"
          ];
          requiredBy = [
            "lldap.service"
            "lldap-seed.service"
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            User = "lldap";
            Group = "lldap";
            UMask = "0077";
          };
          path = [ pkgs.openssl ];
          script = ''
            set -eu
            dir=/var/lib/lldap/linux
            install -d -m0700 "$dir"
            if [ ! -e "$dir/ldaps.crt" ] && [ ! -e "$dir/ldaps.key" ]; then
              openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 3650 \
                -subj /CN=lldap.home.arpa \
                -addext "subjectAltName=DNS:lldap.home.arpa,IP:10.8.0.12" \
                -addext "basicConstraints=critical,CA:FALSE" \
                -keyout "$dir/ldaps.key.new" -out "$dir/ldaps.crt.new"
              mv "$dir/ldaps.key.new" "$dir/ldaps.key"
              mv "$dir/ldaps.crt.new" "$dir/ldaps.crt"
            fi
            test -s "$dir/ldaps.key"
            test -s "$dir/ldaps.crt"
            if [ ! -e "$dir/sssd-smolkitten-password" ]; then
              openssl rand -hex 32 > "$dir/sssd-smolkitten-password"
            fi
            test -s "$dir/sssd-smolkitten-password"
          '';
        };
        systemd.services.lldap-posix-seed = {
          description = "Reconcile stable Linux UID/GID attributes";
          after = [ "lldap-seed.service" ];
          requires = [ "lldap-seed.service" ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            User = "lldap";
            Group = "lldap";
            ExecStart = "${pkgs.python3}/bin/python3 ${../../scripts/lldap-posix.py} ${posixJson}";
          };
        };
        # Declarative user seed via GraphQL (subset of upstream
        # bootstrap.sh: create/update + password, no avatars/schemas, no
        # deletes). Idempotent every boot. NEVER fails the unit: seed
        # problems must not take down the directory (nor the host deploy
        # watching it) — loud ERROR log instead, fixed forward.
        systemd.services.lldap-seed = {
          description = "Seed declarative LLDAP users (idempotent)";
          after = [
            "lldap.service"
            "lldap-secrets-setup.service"
          ];
          requires = [ "lldap.service" ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            User = "lldap";
            Group = "lldap";
          };
          path = with pkgs; [
            curl
            jq
          ];
          script = ''
            set -u
            say() { echo "lldap-seed: $1"; }
            err() { echo "lldap-seed: ERROR: $1" >&2; }
            api() { curl -sf --max-time 15 "$@"; }

            url=http://localhost:17170
            for i in $(seq 1 24); do
              if api "$url/" -o /dev/null; then break; fi
              if [ "$i" = 24 ]; then err "lldap not ready after 2min"; exit 0; fi
              sleep 5
            done

            admin_pw=$(cat /run/lldap/admin-password)
            token=$(jq -n --arg u admin --arg p "$admin_pw" \
              '{username: $u, password: $p}' \
              | api -X POST "$url/auth/simple/login" \
                -H "Content-Type: application/json" -d @- \
              | jq -r .token)
            unset admin_pw
            if [ -z "$token" ] || [ "$token" = "null" ]; then
              err "admin login failed"
              exit 0
            fi

            tmp=$(mktemp -d)
            trap 'rm -rf "$tmp"' EXIT
            jq -n '{query: "query L($filters: RequestFilter){users(filters: $filters){id}}", operationName: "L", variables: {filters: null}}' \
              > "$tmp/list.json"
            jq -c '.[]' ${seedJson} | while read -r user; do
              id=$(jq -r .id <<<"$user")
              # NOTE: never log $user (may carry secrets in future fields).
              exists=$(api -X POST "$url/api/graphql" \
                  -H "Authorization: Bearer $token" \
                  -H "Content-Type: application/json" \
                  -d @"$tmp/list.json" \
                | jq --arg id "$id" '[.data.users[].id] | index($id) != null')
              if [ "$exists" = "true" ]; then op=UpdateUser; field=updateUser; res=ok;
              else op=CreateUser; field=createUser; res="id"; fi
              # NOTE: GraphQL field names are camelCase (createUser), only
              # the input types are PascalCase (CreateUserInput).
              jq -n --argjson u "$(jq -c '{id,email,displayName,firstName,lastName}' <<<"$user")" \
                  --arg op "$op" --arg field "$field" --arg res "$res" \
                  '{query: "mutation M($user: \($op)Input!) {\($field)(user: $user) {\($res)}}", operationName: "M", variables: {user: $u}}' \
                > "$tmp/mut.json"
              # No -f here: we want the body on HTTP errors (diagnosis).
              resp=$(curl -s --max-time 15 -w '\n%{http_code}' -X POST "$url/api/graphql" \
                -H "Authorization: Bearer $token" \
                -H "Content-Type: application/json" \
                -d @"$tmp/mut.json")
              code=$(tail -n 1 <<<"$resp")
              out=$(sed '$d' <<<"$resp")
              if [ "$code" != 200 ]; then
                err "user $id mutation HTTP $code: $(head -c 300 <<<"$out")"
                continue
              fi
              msg=$(jq -r '.errors | if . == null then empty else .[].message end' <<<"$out")
              if [ -n "$msg" ]; then err "user $id: $msg"; continue; fi
              say "user $id ensured"
              pwfile=$(jq -r '.passwordFile // empty' <<<"$user")
              if [ -n "$pwfile" ] && [ -r "$pwfile" ]; then
                if LLDAP_USER_PASSWORD="$(cat "$pwfile")" ${pkgs.lldap}/bin/lldap_set_password \
                    --base-url "$url" --token "$token" --username "$id" >/dev/null 2>&1; then
                  say "user $id password set"
                else
                  err "user $id password set failed"
                fi
              else
                say "user $id has no password file, skipped"
              fi
            done
            # --- Groups + memberships (same fail-open contract: log, continue) ---
            gerr() { jq -r '.errors | if . == null then empty else .[].message end' <<<"$1"; }
            gql() {
              curl -s --max-time 15 -X POST "$url/api/graphql" \
                -H "Authorization: Bearer $token" \
                -H "Content-Type: application/json" -d @"$1"
            }
            jq -n '{query: "{ groups { id displayName } }"}' > "$tmp/groups.json"
            groups_json=$(gql "$tmp/groups.json")
            jq -r '.[]' ${seedGroupsJson} | while read -r name; do
              # Null-safe lookups: NixOS runs unit scripts with `set -e`,
              # an unguarded failing jq would abort the whole seed.
              gid=$(jq --arg n "$name" -r '(.data.groups // [])[] | select(.displayName == $n) | .id // empty' <<<"$groups_json")
              if [ -z "$gid" ]; then
                jq -n --arg n "$name" \
                  '{query: "mutation C($name: String!) { createGroup(name: $name) { id } }", operationName: "C", variables: {name: $n}}' \
                  > "$tmp/cg.json"
                out=$(gql "$tmp/cg.json")
                gid=$(jq -r '.data.createGroup.id // empty' <<<"$out")
                if [ -n "$gid" ]; then say "group $name created (id $gid)";
                else err "group $name: $(gerr "$out" | head -c 300)"; continue; fi
              else
                say "group $name ensured (id $gid)"
              fi
            done
            groups_json=$(gql "$tmp/groups.json")
            jq -c '.[]' ${seedMembershipsJson} | while read -r m; do
              user=$(jq -r .user <<<"$m")
              group=$(jq -r .group <<<"$m")
              gid=$(jq --arg n "$group" -r '(.data.groups // [])[] | select(.displayName == $n) | .id // empty' <<<"$groups_json")
              if [ -z "$gid" ]; then err "membership $user -> $group: group missing"; continue; fi
              jq -n --argjson id "$gid" \
                '{query: "query M($groupId: Int!) { group(groupId: $groupId) { users { id } } }", operationName: "M", variables: {groupId: $id}}' \
                > "$tmp/gm.json"
              member=$(gql "$tmp/gm.json" | jq --arg u "$user" -r '[(.data.group.users // [])[].id] | index($u) != null')
              if [ "$member" = "true" ]; then say "membership $user -> $group ensured"; continue; fi
              jq -n --arg u "$user" --argjson g "$gid" \
                '{query: "mutation A($userId: String!, $groupId: Int!) { addUserToGroup(userId: $userId, groupId: $groupId) { ok } }", operationName: "A", variables: {userId: $u, groupId: $g}}' \
                > "$tmp/am.json"
              out=$(gql "$tmp/am.json")
              msg=$(gerr "$out")
              if [ -n "$msg" ]; then err "membership $user -> $group: $(head -c 300 <<<"$msg")";
              else say "membership $user -> $group added"; fi
            done
            exit 0
          '';
        };
      };
    })
  ];
}
