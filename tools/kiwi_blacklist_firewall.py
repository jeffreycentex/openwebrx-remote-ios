#!/usr/bin/env python3
"""Block the KiwiSDR IP blacklist from an OpenWebRX+ server, using nftables.

Run on the server (Debian, needs the nftables package):

    sudo python3 kiwi_blacklist_firewall.py install     set up, refresh nightly
    sudo kiwi-blacklist update                          refresh now
    sudo kiwi-blacklist status                          show dropped packet count
    sudo kiwi-blacklist uninstall                       remove everything
    python3 kiwi_blacklist_firewall.py print            show the rules only

Only the OpenWebRX+ port is filtered, so this can't block SSH. The rules live
in their own table and leave any other firewall rules alone.
"""
import argparse
import ipaddress
import json
import os
import shutil
import subprocess
import sys
import urllib.request

URL = "http://kiwisdr.com/ip_blacklist/ip_blacklist3.cjson"
TABLE = "inet kiwi_blacklist"
PROGRAM = "/usr/local/sbin/kiwi-blacklist"
CACHE = "/var/lib/kiwi-blacklist/list.cjson"
SERVICE = "/etc/systemd/system/kiwi-blacklist.service"
TIMER = "/etc/systemd/system/kiwi-blacklist.timer"

SERVICE_TEXT = """[Unit]
Description=Load the KiwiSDR IP blacklist
Wants=network-online.target
After=network-online.target nftables.service

[Service]
Type=oneshot
ExecStart={program} update --port {port}

[Install]
WantedBy=multi-user.target
"""

TIMER_TEXT = """[Unit]
Description=Refresh the KiwiSDR IP blacklist nightly

[Timer]
OnCalendar=*-*-* 04:00:00
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
"""


def parse(text):
    """Return (banned, allowed) networks. Kiwi marks exceptions with "+"."""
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
        if net.prefixlen < 8 or net.is_private:
            raise ValueError(f"refusing unexpected range {entry}")
        (allowed if entry.startswith("+") else banned).append(net)
    if len(banned) < 50:
        raise ValueError(f"only {len(banned)} ranges, list looks truncated")
    return banned, allowed


def named_set(name, nets):
    lines = [f"\tset {name} {{", "\t\ttype ipv4_addr", "\t\tflags interval"]
    if nets:
        items = ",\n\t\t\t".join(map(str, ipaddress.collapse_addresses(nets)))
        lines.append(f"\t\telements = {{\n\t\t\t{items}\n\t\t}}")
    return "\n".join(lines + ["\t}"])


def ruleset(text, port):
    banned, allowed = parse(text)
    # nft applies a file as one transaction: create-then-delete makes the
    # delete safe on first run, and there is never a gap without rules.
    return f"""add table {TABLE}
delete table {TABLE}
table {TABLE} {{
{named_set("allowed", allowed)}
{named_set("banned", banned)}
	chain input {{
		type filter hook input priority -10; policy accept;
		tcp dport {port} ip saddr @allowed return
		tcp dport {port} ip saddr @banned counter drop
	}}
}}
"""


def download():
    with urllib.request.urlopen(URL, timeout=30) as r:
        return r.read(5_000_000).decode("utf-8")


def update(port):
    try:
        text = download()
        rules = ruleset(text, port)
        os.makedirs(os.path.dirname(CACHE), exist_ok=True)
        with open(CACHE + ".new", "w", encoding="utf-8") as f:
            f.write(text)
        os.replace(CACHE + ".new", CACHE)
        source = "downloaded list"
    except (OSError, ValueError) as e:
        if not os.path.exists(CACHE):
            sys.exit(f"No list available: {e}")
        print(f"Using the saved list, download failed: {e}", file=sys.stderr)
        with open(CACHE, encoding="utf-8") as f:
            rules = ruleset(f.read(), port)
        source = "saved list"
    subprocess.run(["nft", "-f", "-"], input=rules, text=True, check=True)
    print(f"Blocking the {source} on port {port}")


def install(port):
    if not shutil.which("nft"):
        sys.exit("nft not found. Run: apt install nftables")
    if os.path.realpath(__file__) != PROGRAM:
        shutil.copyfile(__file__, PROGRAM)
    os.chmod(PROGRAM, 0o755)
    with open(SERVICE, "w") as f:
        f.write(SERVICE_TEXT.format(program=PROGRAM, port=port))
    with open(TIMER, "w") as f:
        f.write(TIMER_TEXT)
    update(port)
    subprocess.run(["systemctl", "daemon-reload"], check=True)
    subprocess.run(["systemctl", "enable", "kiwi-blacklist.service"], check=True)
    subprocess.run(["systemctl", "enable", "--now", "kiwi-blacklist.timer"],
                   check=True)


def uninstall():
    subprocess.run(["systemctl", "disable", "--now", "kiwi-blacklist.timer",
                    "kiwi-blacklist.service"])
    subprocess.run(["nft", "delete", "table", *TABLE.split()])
    for path in (SERVICE, TIMER, CACHE, PROGRAM):
        if os.path.exists(path):
            os.remove(path)
    subprocess.run(["systemctl", "daemon-reload"])


def main():
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("command",
                   choices=["install", "update", "status", "uninstall", "print"])
    p.add_argument("--port", type=int, default=8073,
                   help="port OpenWebRX+ listens on (default 8073)")
    args = p.parse_args()
    if args.command == "print":
        print(ruleset(download(), args.port), end="")
        return
    if os.geteuid() != 0:
        sys.exit("Run this with sudo")
    if args.command == "install":
        install(args.port)
    elif args.command == "update":
        update(args.port)
    elif args.command == "status":
        subprocess.run(["nft", "list", "chain", *TABLE.split(), "input"])
    else:
        uninstall()


if __name__ == "__main__":
    main()
