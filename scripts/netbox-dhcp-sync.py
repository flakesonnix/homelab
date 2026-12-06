#!/usr/bin/env python3
"""Reconcile dnsmasq leases without taking ownership of manual IP records."""

import argparse
import ipaddress
import json
import re
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

MARKER = "dnsmasq DHCP lease; "
NETWORKS = (ipaddress.ip_network("10.8.0.0/24"), ipaddress.ip_network("fd00:cafe:1::/64"))
LABEL = re.compile(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\Z")


def dns_name(hostname):
    hostname = hostname.lower().rstrip(".")
    if hostname == "*":
        return ""
    labels = hostname.split(".")
    if not all(LABEL.fullmatch(label) for label in labels):
        return ""
    if len(labels) == 1:
        hostname += ".home.arpa"
    elif not hostname.endswith(".home.arpa"):
        return ""
    return hostname if len(hostname) <= 253 else ""


def static_dns(records):
    names = {}
    for record in records:
        parts = record.split(",")
        addresses = set()
        for part in parts:
            try:
                addresses.add(str(ipaddress.ip_address(part)))
            except ValueError:
                pass
        for part in parts:
            name = dns_name(part)
            if name:
                names.setdefault(name, set()).update(addresses)
    return names


def parse_leases(text, now, dns_records=None):
    dns_records = dns_records or {}
    leases = {}
    for line in text.splitlines():
        if not line.strip() or line.startswith("duid "):
            continue
        fields = line.split()
        if len(fields) != 5:
            raise ValueError("Invalid dnsmasq lease file; refusing to reconcile")
        expires = int(fields[0])
        address = ipaddress.ip_address(fields[2])
        network = next((net for net in NETWORKS if address in net), None)
        if network is None or (expires and expires <= now):
            continue
        ip = str(address)
        if ip in leases:
            raise ValueError("Duplicate IP address in dnsmasq lease file")
        hostname = dns_name(fields[3])
        # A static dnsmasq host-record can override a VM's lease hostname
        # (e.g. the LibreNMS web alias resolves to mireo, not the guest).
        resolved_name = hostname if hostname not in dns_records or ip in dns_records[hostname] else ""
        leases[ip] = {
            "address": f"{ip}/{network.prefixlen}",
            "status": "dhcp",
            "dns_name": resolved_name,
            "description": f"{MARKER}hostname {hostname or 'unknown'}; client {fields[1]}; expires {expires or 'never'}",
        }
    return leases


def read_lease_snapshot(path):
    # dnsmasq can rewrite the lease file in place. Never reconcile a snapshot
    # that changes while being read; a subsequent timer run can retry safely.
    for _ in range(3):
        first = Path(path).read_text()
        time.sleep(0.1)
        if first == Path(path).read_text():
            return first
    raise ValueError("dnsmasq lease file is changing; retry on the next run")


class NetBox:
    def __init__(self, base_url, host, token):
        self.base_url = base_url.rstrip("/")
        self.headers = {
            "Authorization": f"Bearer {token}",
            "Host": host,
            "Accept": "application/json",
        }

    def request(self, path, method="GET", data=None):
        headers = dict(self.headers)
        payload = None
        if data is not None:
            payload = json.dumps(data).encode()
            headers["Content-Type"] = "application/json"
        request = urllib.request.Request(self.base_url + path, data=payload, headers=headers, method=method)
        with urllib.request.urlopen(request, timeout=15) as response:
            return json.load(response)

    def addresses(self):
        offset = 0
        while True:
            page = self.request(f"/api/ipam/ip-addresses/?limit=100&offset={offset}")
            results = page["results"]
            yield from results
            if not page["next"]:
                break
            if not results:
                raise ValueError("Invalid NetBox pagination")
            offset += len(results)


def reconcile(api, leases, static_addresses):
    existing = {}
    managed = []
    for record in api.addresses():
        if record.get("vrf") is not None:
            continue
        ip = str(ipaddress.ip_interface(record["address"]).ip)
        existing.setdefault(ip, []).append(record)
        if record.get("description", "").startswith(MARKER):
            managed.append((ip, record))

    for ip, lease in leases.items():
        records = existing.get(ip, [])
        if not records:
            # The separate static reconciler owns these addresses and must not
            # accidentally adopt a record that this service later deprecates.
            if ip not in static_addresses:
                api.request("/api/ipam/ip-addresses/", "POST", lease)
            continue
        for record in records:
            if not record.get("description", "").startswith(MARKER):
                continue
            desired = {key: value for key, value in lease.items() if key != "address"}
            current = {key: record.get(key) for key in desired}
            current["status"] = (current["status"] or {}).get("value")
            if current != desired:
                api.request(f"/api/ipam/ip-addresses/{record['id']}/", "PATCH", desired)

    # Never delete IPs. Only records created by this sync can become deprecated;
    # a returning lease changes them back to DHCP on the next pass.
    for ip, record in managed:
        if ip not in leases and record.get("status", {}).get("value") != "deprecated":
            api.request(f"/api/ipam/ip-addresses/{record['id']}/", "PATCH", {"status": "deprecated"})


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--lease-file", required=True)
    parser.add_argument("--static-file", required=True)
    parser.add_argument("--dns-file", required=True)
    parser.add_argument("--url", required=True)
    parser.add_argument("--host", required=True)
    parser.add_argument("--token-file", required=True)
    args = parser.parse_args()
    dns_records = static_dns(json.loads(Path(args.dns_file).read_text()))
    leases = parse_leases(read_lease_snapshot(args.lease_file), time.time(), dns_records)
    static_addresses = set(json.loads(Path(args.static_file).read_text()))
    token = Path(args.token_file).read_text().strip()
    if not token:
        raise ValueError("NetBox token is empty")
    reconcile(NetBox(args.url, args.host, token), leases, static_addresses)
    print(f"Reconciled {len(leases)} active DHCP leases")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, urllib.error.URLError) as exc:
        print(f"DHCP sync failed: {exc}", file=sys.stderr)
        sys.exit(1)
