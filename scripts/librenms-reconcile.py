#!/usr/bin/env python3
"""Add configured hosts to LibreNMS without altering existing devices."""

import argparse
import ipaddress
import json
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path


class LibreNMS:
    def __init__(self, base_url, host, token):
        self.url = base_url.rstrip("/") + "/api/v0/devices"
        self.headers = {"X-Auth-Token": token, "Host": host, "Accept": "application/json"}

    def request(self, data=None):
        headers = dict(self.headers)
        payload = None
        if data is not None:
            payload = json.dumps(data).encode()
            headers["Content-Type"] = "application/json"
        request = urllib.request.Request(self.url, data=payload, headers=headers)
        with urllib.request.urlopen(request, timeout=15) as response:
            result = json.load(response)
        if result.get("status") != "ok":
            raise ValueError("LibreNMS API returned an unsuccessful response")
        return result

    def devices_when_ready(self):
        # Caddy can start before PHP-FPM is listening; do not retry failed
        # credentials, permissions, or other permanent HTTP errors.
        for attempt in range(30):
            try:
                return self.request()["devices"]
            except urllib.error.HTTPError as error:
                if error.code not in (502, 503, 504) or attempt == 29:
                    raise
            except urllib.error.URLError:
                if attempt == 29:
                    raise
            time.sleep(2)


def reconcile(api, desired):
    existing = api.devices_when_ready()
    known = set()
    for device in existing:
        for field in ("hostname", "ip", "overwrite_ip"):
            value = device.get(field)
            if value:
                known.add(str(value).lower())
    added = 0
    for device in desired:
        ip = str(ipaddress.ip_address(device["hostname"]))
        if ip in known:
            continue
        # No SNMP credentials are configured. Ping-only devices provide
        # reachability without guessing credentials or probing unrelated IPs.
        api.request({
            "hostname": ip,
            "display_template": device["display_template"],
            "snmp_disable": True,
            "force_add": True,
        })
        known.add(ip)
        added += 1
    return added


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--devices", required=True)
    parser.add_argument("--token-file", required=True)
    parser.add_argument("--url", required=True)
    parser.add_argument("--host", required=True)
    args = parser.parse_args()
    token = Path(args.token_file).read_text().strip()
    if not token:
        raise ValueError("LibreNMS API token is empty")
    devices = json.loads(Path(args.devices).read_text())
    added = reconcile(LibreNMS(args.url, args.host, token), devices)
    print(f"LibreNMS: {added} devices added; {len(devices)} configured")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, urllib.error.URLError) as exc:
        print(f"LibreNMS reconciliation failed: {exc}", file=sys.stderr)
        sys.exit(1)
