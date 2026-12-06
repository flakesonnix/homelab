import copy
import importlib.util
import json
import sys
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("posix_seed", sys.argv[1])
seed = importlib.util.module_from_spec(spec)
spec.loader.exec_module(seed)
CONFIG = json.loads(Path(sys.argv[2]).read_text())


class Directory:
    def __init__(self):
        self.state = {
            "schema": {
                "userSchema": {"attributes": []},
                "groupSchema": {"attributes": []},
            },
            "users": [
                {"id": name, "attributes": []}
                for name in [*CONFIG["users"], "mopidy", "sssd-smolkitten"]
            ],
            "groups": [
                {"id": 8, "displayName": CONFIG["group"]["name"], "attributes": []}
            ],
        }
        self.calls = []

    def query(self, query, variables=None):
        if variables is None:
            return copy.deepcopy(self.state)
        self.calls.append((query, variables))
        if "Attribute(" in query:
            kind = "user" if "addUserAttribute" in query else "group"
            self.state["schema"][kind + "Schema"]["attributes"].append(
                {
                    "name": variables["name"].lower(),
                    "attributeType": variables["type"],
                    "isList": False,
                }
            )
        else:
            kind = "users" if "updateUser" in query else "groups"
            entry = variables["entry"]
            target = next(item for item in self.state[kind] if item["id"] == entry["id"])
            values = seed.attributes(target)
            for item in entry["insertAttributes"]:
                values[item["name"].lower()] = item["value"]
            target["attributes"] = [
                {"name": name, "value": value} for name, value in values.items()
            ]
        return {}


class PosixTests(unittest.TestCase):
    def test_seed_and_repeat(self):
        self.assertEqual(CONFIG["users"], {"lucy": 20001, "natasha": 20002, "test": 20003})
        directory = Directory()
        seed.reconcile(directory, CONFIG)
        for user in directory.state["users"]:
            attributes = seed.attributes(user)
            if user["id"] not in CONFIG["users"]:
                self.assertEqual(attributes, {})
                continue
            self.assertEqual(attributes["uidnumber"], [str(CONFIG["users"][user["id"]])])
            self.assertEqual(attributes["gidnumber"], ["20000"])
            self.assertEqual(attributes["homedirectory"], [f"/home/{user['id']}"])
            self.assertEqual(attributes["loginshell"], ["/bin/bash"])
        self.assertEqual(
            seed.attributes(directory.state["groups"][0])["gidnumber"], ["20000"]
        )
        self.assertEqual(len(directory.calls), 9)  # Five attributes + four entries.
        self.assertNotIn("password", json.dumps(directory.calls).lower())
        directory.calls.clear()
        seed.reconcile(directory, CONFIG)
        self.assertEqual(directory.calls, [])

    def test_refuse_uid_or_gid_change(self):
        for kind, name in (("users", "uidNumber"), ("users", "gidNumber"), ("groups", "gidNumber")):
            with self.subTest(kind=kind, name=name):
                directory = Directory()
                directory.state[kind][0]["attributes"] = [{"name": name, "value": ["30000"]}]
                with self.assertRaisesRegex(ValueError, "renumber"):
                    seed.reconcile(directory, CONFIG)
                self.assertEqual(directory.calls, [])

    def test_refuse_colliding_ids(self):
        for kind, name, value in (
            ("users", "uidNumber", "20001"),
            ("groups", "gidNumber", "20000"),
        ):
            with self.subTest(kind=kind):
                directory = Directory()
                if kind == "groups":
                    directory.state[kind].append(
                        {"id": 9, "displayName": "other", "attributes": []}
                    )
                directory.state[kind][-1]["attributes"] = [{"name": name, "value": [value]}]
                with self.assertRaisesRegex(ValueError, "already assigned"):
                    seed.reconcile(directory, CONFIG)
                self.assertEqual(directory.calls, [])

    def test_refuse_missing_user_or_group(self):
        for kind in ("users", "groups"):
            directory = Directory()
            directory.state[kind].pop(0)
            with self.assertRaisesRegex(ValueError, "first"):
                seed.reconcile(directory, CONFIG)
            self.assertEqual(directory.calls, [])

    def test_refuse_bad_schema(self):
        directory = Directory()
        directory.state["schema"]["userSchema"]["attributes"].append(
            {"name": "uidnumber", "attributeType": "STRING", "isList": False}
        )
        with self.assertRaisesRegex(ValueError, "Incompatible"):
            seed.reconcile(directory, CONFIG)

    def test_refuse_duplicate_or_system_uids(self):
        for uid in (20001, 1000, "20004", True):
            config = copy.deepcopy(CONFIG)
            config["users"]["test"] = uid
            directory = Directory()
            with self.assertRaisesRegex(ValueError, "UIDs"):
                seed.reconcile(directory, config)
            self.assertEqual(directory.calls, [])


unittest.main(argv=[sys.argv[0]])
