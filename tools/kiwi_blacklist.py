#!/usr/bin/env python3
"""Convert the KiwiSDR IP blacklist for OpenWebRX+ (1.2.133 or later).

OpenWebRX+ has a "Banned networks" setting, but it only understands whole-octet
wildcards (1.2.3.*), not CIDR ranges or exceptions. This expands the Kiwi list
into that form, leaving out the addresses Kiwi whitelists with a leading "+".

    python3 tools/kiwi_blacklist.py | pbcopy

Then paste into Settings > General settings > Banned networks.
Pass a file name to read a saved copy instead of downloading.
"""
import ipaddress
import json
import sys
import urllib.request

URL = "http://kiwisdr.com/ip_blacklist/ip_blacklist3.cjson"


def parse(text):
    body = "\n".join(l for l in text.splitlines() if not l.startswith("//"))
    banned, allowed = [], []
    for entry in json.loads(body):
        if not entry:
            continue  # the list ends with a null
        addr, _, prefix = entry.lstrip("+").partition("/")
        # Python rejects leading zeros, and the list has one ("103.68.194.00")
        addr = ".".join(str(int(octet)) for octet in addr.split("."))
        net = ipaddress.IPv4Network(f"{addr}/{prefix or 32}", strict=False)
        # The download is plain http, so don't trust it blindly
        if net.prefixlen < 8:
            raise ValueError(f"refusing suspiciously large range {entry}")
        (allowed if entry.startswith("+") else banned).append(net)
    if len(banned) < 50:
        raise ValueError(f"only {len(banned)} ranges, list looks truncated")
    return banned, allowed


def subtract(banned, allowed):
    nets = list(ipaddress.collapse_addresses(banned))
    for ok in allowed:
        kept = []
        for net in nets:
            if ok.supernet_of(net):
                continue
            kept.extend(net.address_exclude(ok) if ok.subnet_of(net) else [net])
        nets = kept
    return sorted(ipaddress.collapse_addresses(nets))


def wildcards(net):
    size = -(-net.prefixlen // 8) * 8  # round up to a whole octet
    for sub in net.subnets(new_prefix=size):
        octets = str(sub.network_address).split(".")[: size // 8]
        yield ".".join(octets + ["*"] * (4 - len(octets)))


def main():
    if len(sys.argv) > 1:
        with open(sys.argv[1], encoding="utf-8") as f:
            text = f.read()
    else:
        with urllib.request.urlopen(URL, timeout=30) as r:
            text = r.read().decode("utf-8")
    banned, allowed = parse(text)
    patterns = [w for net in subtract(banned, allowed) for w in wildcards(net)]
    print(",".join(patterns))
    print(f"{len(banned)} ranges, {len(allowed)} exceptions -> "
          f"{len(patterns)} patterns", file=sys.stderr)


if __name__ == "__main__":
    main()
