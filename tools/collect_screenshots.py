#!/usr/bin/env python3
"""Sorts exported test attachments into App Store Connect's display sizes.

    collect_screenshots.py <xcresulttool export folder> <output folder>

Checks each picture's size, and saves it as JPEG: App Store Connect refuses
alpha channels, and the files are small enough to commit.
"""
import json
import pathlib
import re
import subprocess
import sys

# https://developer.apple.com/help/app-store-connect/reference/screenshot-specifications/
SIZES = {
    (1320, 2868): "iphone-large", (1206, 2622): "iphone-medium", (2007, 2853): "iphone-duo-inner",
    (1398, 2034): "iphone-duo-outer", (2064, 2752): "ipad-13",
}


def size(path):
    out = subprocess.run(["sips", "-g", "pixelWidth", "-g", "pixelHeight", str(path)], capture_output=True, text=True, check=True)
    return tuple(int(n) for n in re.findall(r"pixel(?:Width|Height): (\d+)", out.stdout))


source, target = map(pathlib.Path, sys.argv[1:])
count = 0
for test in json.loads((source / "manifest.json").read_text()):
    for item in test["attachments"]:
        match = re.match(r"(?:inner-|cover-)?(\d\d-[a-z-]+)", item["suggestedHumanReadableName"])
        if not match:
            continue
        path = source / item["exportedFileName"]
        width, height = size(path)
        # The Duo's inner display comes out a pixel short each way.
        short, long = min(width, height), max(width, height)
        exact = next((s for s in SIZES if abs(s[0] - short) <= 2 and abs(s[1] - long) <= 2), None)
        if exact is None:
            sys.exit(f"{path.name} is {width} × {height}, which App Store Connect doesn't accept.")
        folder = SIZES[exact]
        width, height = exact if width < height else exact[::-1]
        out = target / folder / f"{match[1].rstrip('-')}.jpg"
        out.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(["sips", "-z", str(height), str(width), "-s", "format", "jpeg", "-s", "formatOptions", "90",
                        str(path), "--out", str(out)],
                       capture_output=True, check=True)
        print(out, f"{width} × {height}")
        count += 1
if not count:
    sys.exit("No screenshots in the test results.")
