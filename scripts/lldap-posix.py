#!/usr/bin/env python3
"""Reconcile Linux identities without changing passwords or existing numeric IDs."""

import argparse
import json
from pathlib import Path
from urllib.request import Request, urlopen


class Directory:
    def __init__(self, url, password_file):
        self.url = url.rstrip("/")
        self.token = None
        password = Path(password_file).read_text().rstrip("\r\n")
        self.token = self.request(
            "/auth/simple/login", {"username": "admin", "password": password}
        )["token"]

    def request(self, path, body):
        headers = {"Content-Type": "application/json"}
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"
        request = Request(
            self.url + path, json.dumps(body).encode(), headers, method="POST"
        )
        with urlopen(request, timeout=15) as response:
            return json.load(response)

    def query(self, query, variables=None):
        response = self.request(
            "/api/graphql", {"query": query, "variables": variables or {}}
        )
        if response.get("errors"):
            raise RuntimeError("LLDAP rejected the POSIX reconciliation request")
        return response["data"]


def attributes(entry):
    return {item["name"].lower(): item["value"] for item in entry["attributes"]}


def reconcile(directory, config):
    users = config["users"]
    group = config["group"]
    uids = list(users.values())
    if len(set(uids)) != len(uids) or any(
        type(uid) is not int or uid < 20000 for uid in uids
    ):
        raise ValueError("POSIX UIDs must be unique integers >= 20000")
    if type(group["gid"]) is not int or group["gid"] < 20000:
        raise ValueError("POSIX GID must be an integer >= 20000")
    if any(not name or "/" in name or name in (".", "..") for name in users):
        raise ValueError("Invalid POSIX username")

    state = directory.query(
        """{
          schema {
            userSchema { attributes { name attributeType isList } }
            groupSchema { attributes { name attributeType isList } }
          }
          users { id attributes { name value } }
          groups { id displayName attributes { name value } }
        }"""
    )
    existing_users = {user["id"]: user for user in state["users"]}
    existing_groups = {item["displayName"]: item for item in state["groups"]}
    if not set(users) <= existing_users.keys() or group["name"] not in existing_groups:
        raise ValueError("Seed the configured LDAP users and Linux group first")

    # Refuse silent UID/GID changes: existing files would keep the old ownership.
    for user in state["users"]:
        values = attributes(user)
        if user["id"] in users:
            desired = {
                "uidnumber": [str(users[user["id"]])],
                "gidnumber": [str(group["gid"])],
            }
            for name, value in desired.items():
                if name in values and values[name] != value:
                    raise ValueError(f"Refusing to renumber LDAP user {user['id']}")
        elif any(str(uid) in values.get("uidnumber", []) for uid in uids):
            raise ValueError("Configured POSIX UID is already assigned")
    for item in state["groups"]:
        value = attributes(item).get("gidnumber")
        if item["displayName"] == group["name"]:
            if value is not None and value != [str(group["gid"])]:
                raise ValueError("Refusing to renumber the Linux group")
        elif value == [str(group["gid"])]:
            raise ValueError("Configured POSIX GID is already assigned")

    for kind, wanted in (
        (
            "User",
            {
                "uidNumber": "INTEGER",
                "gidNumber": "INTEGER",
                "homeDirectory": "STRING",
                "loginShell": "STRING",
            },
        ),
        ("Group", {"gidNumber": "INTEGER"}),
    ):
        schema = {
            item["name"].lower(): item
            for item in state["schema"][kind.lower() + "Schema"]["attributes"]
        }
        for name, attribute_type in wanted.items():
            existing = schema.get(name.lower())
            if existing:
                if existing["attributeType"] != attribute_type or existing["isList"]:
                    raise ValueError(f"Incompatible existing LDAP attribute {name}")
                continue
            directory.query(
                f"""mutation($name: String!, $type: AttributeType!) {{
                  add{kind}Attribute(name: $name, attributeType: $type,
                    isList: false, isVisible: true, isEditable: false) {{ ok }}
                }}""",
                {"name": name, "type": attribute_type},
            )

    def update(kind, entry, identity, wanted):
        current = attributes(entry)
        changed = [
            {"name": name, "value": [str(value)]}
            for name, value in wanted.items()
            if current.get(name.lower()) != [str(value)]
        ]
        if changed:
            field = kind.lower()
            directory.query(
                f"""mutation($entry: Update{kind}Input!) {{
                  update{kind}({field}: $entry) {{ ok }}
                }}""",
                {"entry": {"id": identity, "insertAttributes": changed}},
            )

    entry = existing_groups[group["name"]]
    update("Group", entry, entry["id"], {"gidNumber": group["gid"]})
    for name, uid in users.items():
        update(
            "User",
            existing_users[name],
            name,
            {
                "uidNumber": uid,
                "gidNumber": group["gid"],
                "homeDirectory": f"/home/{name}",
                "loginShell": "/bin/bash",
            },
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("config")
    parser.add_argument("--url", default="http://127.0.0.1:17170")
    parser.add_argument("--password-file", default="/run/lldap/admin-password")
    args = parser.parse_args()
    config = json.loads(Path(args.config).read_text())
    reconcile(Directory(args.url, args.password_file), config)
    print("LLDAP Linux identities reconciled; passwords and existing IDs preserved")


if __name__ == "__main__":
    main()
