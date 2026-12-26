#!/usr/bin/env python3
"""A pretend OpenWebRX+ receiver for screenshots and trying out the app.

    python3 tools/demo_receiver.py [--host 127.0.0.1] [--port 8073] [--tone]

Speaks just enough of the protocol for OpenWebRX Remote: profiles, waterfall,
signal level, audio and decoded data. Everything it sends is invented: the
stations, callsigns, aircraft and mesh nodes do not exist. Audio is silent
unless --tone is given. Python standard library only.
"""
import argparse
import asyncio
import base64
import hashlib
import json
import math
import random
import struct
import time
import zlib

BINS = 4096
LINES = 320          # distinct waterfall lines per profile, then they repeat
LINES_PER_SECOND = 30
NOISE_DB = -92.0

# id: (name, center Hz, sample rate, start Hz, start mode, [(kind, Hz, dB)])
PROFILES = {
    "wx": ("Weather 162.0-163.0", 162_500_000, 1_000_000, 162_550_000, "nfm", [
        ("voice", 162_400_000, -70), ("voice", 162_475_000, -78), ("voice", 162_550_000, -42),
        ("burst", 162_250_000, -68), ("burst", 162_800_000, -62), ("burst", 162_710_000, -74)]),
    "fm": ("FM Broadcast 97.8-100.2", 99_000_000, 2_400_000, 98_500_000, "bcfm", [
        ("hd", 98_500_000, -38), ("wfm", 99_300_000, -50), ("hd", 99_900_000, -58), ("wfm", 98_000_000, -64)]),
    "uhf": ("70cm 442.8-445.2", 444_000_000, 2_400_000, 444_100_000, "nfm", [
        ("dmr", 444_100_000, -48), ("voice", 443_400_000, -62), ("dmr", 444_800_000, -66),
        ("burst", 443_050_000, -60), ("voice", 444_500_000, -72)]),
    "vhf": ("2m 143.8-146.2", 145_000_000, 2_400_000, 144_390_000, "nfm", [
        ("burst", 144_390_000, -48), ("voice", 145_230_000, -60), ("burst", 145_825_000, -70),
        ("voice", 145_450_000, -72)]),
    "air": ("Airband 128.8-131.8", 130_300_000, 3_000_000, 130_025_000, "am", [
        ("burst", 129_125_000, -62), ("burst", 130_025_000, -56), ("burst", 130_425_000, -66),
        ("burst", 131_550_000, -46), ("am", 129_700_000, -60), ("am", 130_900_000, -72)]),
    "mesh": ("Mesh 905.5-911.5", 908_500_000, 6_000_000, 906_875_000, "nfm", [
        ("lora250", 906_875_000, -58), ("lora62", 910_525_000, -62), ("burst", 908_100_000, -74)]),
}
MODES = ["am", "sam", "lsb", "usb", "cw", "nfm", "wfm", "bcfm", "hdr", "dmr", "ysf", "dstar", "nxdn", "p25", "m17",
         "packet", "acars", "vdl2", "meshtastic", "meshcore"]
BOOKMARKS = [("Weather 1", 162_550_000, "nfm"), ("Demo FM", 98_500_000, "hdr"), ("99.3 FM", 99_300_000, "bcfm"),
             ("DMR", 444_100_000, "dmr"), ("Repeater", 443_400_000, "nfm"), ("APRS", 144_390_000, "packet"),
             ("ACARS", 131_550_000, "acars"), ("LongFast", 906_875_000, "meshtastic")]

SONG = {"station": "DEMO-FM", "title": "Signals at Dusk", "artist": "The Example Band", "genre": "Alternative"}
DMR_CALLS = [(0, 1234501, "N0CALL", "Alex", 91), (1, 1234502, "Q1ABC", "Sam", 9), (0, 1234503, "Q2XYZ", "Robin", 91),
             (1, 1234504, "Q3DEF", "Casey", 9), (0, 1234505, "Q4GHI", "Jamie", 3100), (1, 1234506, "Q5JKL", "Morgan", 9)]
PACKETS = {
    "packet": [
        {"source": "Q1ABC-9", "comment": "On the road, monitoring 146.520", "lat": 30.0, "lon": -98.0},
        {"type": "object", "object": "NET-7PM", "source": "Q2XYZ", "comment": "Weekly net tonight, all welcome", "lat": 30.1, "lon": -98.1},
        {"source": "Q3DEF-13", "comment": "Backyard station", "lat": 30.2, "lon": -98.2,
         "weather": {"temperature": 21.4, "humidity": 48, "barometricpressure": 1016.2}},
        {"source": "Q4GHI-7", "comment": "Hiking the ridge trail", "lat": 30.3, "lon": -98.3},
    ],
    "acars": [
        {"aircraft": "N0123X", "flight": "XX0417", "type": "Weather request", "message": "REQUEST WX KDEM KEXA"},
        {"aircraft": "N0456X", "flight": "XX0932", "type": "Position report", "message": "POS N3012W09815 FL350\nETA 1842 FUEL 0126", "lat": 30.2, "lon": -98.25},
        {"aircraft": "N0789X", "flight": "XX1208", "type": "Gate information", "message": "ARR GATE B12\nBAGGAGE CLAIM 4"},
        {"aircraft": "N0246X", "flight": "XX0055", "type": "Position report", "message": "POS N3048W09732 FL310", "lat": 30.8, "lon": -97.53},
    ],
    "meshtastic": [
        {"src": 0x0A0B0C01, "dst": 0xFFFFFFFF, "longName": "Hilltop Relay", "type": "NODEINFO_APP", "device": "Solar router", "comment": "52 bytes, hop 0/3"},
        {"src": 0x0A0B0C02, "dst": 0xFFFFFFFF, "longName": "Trail Node", "type": "POSITION_APP", "altitude": 412, "lat": 30.1, "lon": -98.2, "comment": "38 bytes, hop 1/3"},
        {"src": 0x0A0B0C03, "dst": 0xFFFFFFFF, "longName": "Garden Shed", "type": "TELEMETRY_APP", "battery": 4.11, "weather": {"temperature": 18.6, "humidity": 55}, "comment": "44 bytes, hop 2/3"},
        {"src": 0x0A0B0C04, "dst": 0xFFFFFFFF, "longName": "Base Camp", "type": "TEXT_MESSAGE_APP", "message": "Coffee is on at the shelter", "comment": "41 bytes, hop 1/3"},
    ],
}


def png(size=300):
    """Made-up cover art: a sunset over waves."""
    rows = bytearray()
    for y in range(size):
        rows.append(0)
        for x in range(size):
            t = y / size
            r, g, b = 40 + 200 * t, 30 + 90 * t, 110 + 20 * t
            if math.hypot(x - size / 2, y - size * 0.55) < size * 0.24:
                r, g, b = 255, 214 - 60 * t, 120
            for i in range(4):
                if y > size * (0.62 + i * 0.1) + 8 * math.sin(x / 22 + i * 1.9):
                    r, g, b = 70 - i * 14, 40 - i * 6, 120 - i * 20
            rows += bytes((int(r), int(g), int(b)))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(rows))) + chunk(b"IEND", b""))


def make_waterfall(profile):
    """Precomputed frames: type byte 1, then little-endian Float32 dB per bin."""
    _, center, rate, _, _, signals = PROFILES[profile]
    rng = random.Random(profile)
    hz_per_bin = rate / BINS
    pool = [rng.gauss(0, 2.2) for _ in range(BINS * 3)]
    bursts = {}
    for index, (kind, _, _) in enumerate(signals):
        if kind in ("burst", "lora250", "lora62"):
            spans, line = [], rng.randrange(20)
            while line < LINES:
                length = rng.randrange(6, 22)
                spans.append((line, line + length))
                line += length + rng.randrange(14, 60)
            bursts[index] = spans
    frames = []
    for line in range(LINES):
        start = rng.randrange(BINS * 2)
        bins = [NOISE_DB + v for v in pool[start:start + BINS]]

        def add(low, high, shape):
            first = max(0, int((low - center) / hz_per_bin + BINS / 2))
            last = min(BINS - 1, int((high - center) / hz_per_bin + BINS / 2))
            for b in range(first, last + 1):
                hz = (b - BINS / 2) * hz_per_bin + center
                bins[b] = max(bins[b], shape(hz) + rng.gauss(0, 2.5))

        for index, (kind, f, dB) in enumerate(signals):
            if index in bursts:
                span = next((s for s in bursts[index] if s[0] <= line < s[1]), None)
                if span is None:
                    continue
                if kind == "burst":
                    add(f - 6000, f + 6000, lambda hz: dB - abs(hz - f) / 700)
                else:
                    half = 125_000 if kind == "lora250" else 31_250
                    add(f - half, f + half, lambda hz: dB - 3)
            elif kind == "voice":
                width = 2500 + 4500 * abs(math.sin(line / 5 + index) * math.sin(line / 17))
                add(f - 9000, f + 9000, lambda hz: dB - 18 * (abs(hz - f) / width) ** 2)
            elif kind == "am":
                add(f - 4000, f + 4000, lambda hz: dB if abs(hz - f) < hz_per_bin else dB - 18 - abs(hz - f) / 400)
            elif kind == "dmr":
                add(f - 7000, f + 7000, lambda hz: dB - (abs(hz - f) / 3500) ** 4)
            else:
                width = 45_000 + 40_000 * abs(math.sin(line / 4 + index) * math.sin(line / 13 + index))
                add(f - 110_000, f + 110_000, lambda hz: dB - 9 * (abs(hz - f) / width) ** 2)
                if kind == "hd":
                    for side in (-1, 1):
                        low, high = sorted((f + side * 130_000, f + side * 198_000))
                        add(low, high, lambda hz: dB - 22)
        frames.append(b"\x01" + struct.pack(f"<{BINS}f", *bins))
    return frames


class Client:
    def __init__(self, reader, writer, server):
        self.reader, self.writer, self.server = reader, writer, server
        self.profile, self.mode, self.decoder = "wx", "nfm", None
        self.offset, self.program, self.running = 0, 0, False
        self.rate, self.hd_rate, self.changed = 12_000, 48_000, asyncio.Event()

    # WebSocket framing

    def frame(self, opcode, data):
        n = len(data)
        head = bytes([0x80 | opcode])
        head += bytes([n]) if n < 126 else b"\x7e" + struct.pack(">H", n) if n < 65536 else b"\x7f" + struct.pack(">Q", n)
        self.writer.write(head + data)

    def send(self, kind, value):
        self.frame(1, json.dumps({"type": kind, "value": value}).encode())

    async def receive(self):
        """The next text message, or None when the client leaves."""
        message = b""
        while True:
            first, second = await self.reader.readexactly(2)
            length = second & 127
            if length >= 126:
                size = 2 if length == 126 else 8
                length = int.from_bytes(await self.reader.readexactly(size), "big")
            if length > 65536 or not second & 128:
                return None
            mask = await self.reader.readexactly(4)
            data = bytes(b ^ mask[i & 3] for i, b in enumerate(await self.reader.readexactly(length)))
            opcode = first & 15
            if opcode == 8:
                return None
            if opcode == 9:
                self.frame(10, data)
            elif opcode in (0, 1):
                message += data
                if first & 128:
                    return message.decode("utf-8", "replace")

    async def upgrade(self):
        head = (await self.reader.readuntil(b"\r\n\r\n")).decode("latin-1")
        headers = dict(line.split(": ", 1) for line in head.split("\r\n")[1:] if ": " in line)
        key = next((v for k, v in headers.items() if k.lower() == "sec-websocket-key"), None)
        if key is None:
            body = b"Demo OpenWebRX receiver. Connect with OpenWebRX Remote.\n"
            self.writer.write(b"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nConnection: close\r\nContent-Length: "
                              + str(len(body)).encode() + b"\r\n\r\n" + body)
            return False
        accept = base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest())
        self.writer.write(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                          b"Sec-WebSocket-Accept: " + accept + b"\r\n\r\n")
        return True

    # Session

    def send_profile(self):
        _, center, rate, start, mode, _ = PROFILES[self.profile]
        self.mode, self.decoder, self.offset = mode, None, start - center
        self.send("config", {"sdr_id": "demo", "profile_id": self.profile, "center_freq": center, "samp_rate": rate,
                             "start_freq": start, "start_mod": mode, "audio_compression": "none",
                             "fft_compression": "none", "allow_center_freq_changes": False, "squelch_auto_margin": 10})

    async def run(self):
        if not await self.upgrade():
            return
        hello = await self.receive()
        if hello is None or not hello.startswith("SERVER DE CLIENT"):
            return
        self.frame(1, b"CLIENT DE SERVER server=openwebrx version=v1.2-demo")
        self.send("receiver_details", {"receiver_name": "Demo Receiver", "receiver_location": "Example City"})
        self.send("modes", [{"modulation": m} for m in MODES])
        self.send_profile()
        self.send("profiles", [{"id": f"demo|{k}", "name": p[0]} for k, p in PROFILES.items()])
        self.send("bookmarks", [{"name": n, "frequency": f, "modulation": m} for n, f, m in BOOKMARKS])
        self.send("clients", 1)
        tasks = [asyncio.create_task(t) for t in (self.stream(), self.decode())]
        try:
            while (text := await self.receive()) is not None:
                try:
                    message = json.loads(text)
                    self.handle(message.get("type"), message)
                except (ValueError, TypeError, AttributeError, KeyError):
                    continue
        finally:
            for task in tasks:
                task.cancel()

    def handle(self, kind, message):
        params = message.get("params") or {}
        if kind == "connectionproperties":
            self.rate = min(max(int(params.get("output_rate", self.rate)), 8000), 48_000)
            self.hd_rate = min(max(int(params.get("hd_output_rate", self.hd_rate)), 8000), 48_000)
        elif kind == "selectprofile":
            profile = str(params["profile"]).removeprefix("demo|")
            if profile in PROFILES:
                self.profile = profile
                self.send_profile()
                self.changed.set()
        elif kind == "dspcontrol":
            self.running = self.running or message.get("action") == "start"
            self.mode = params.get("mod", self.mode)
            self.offset = params.get("offset_freq", self.offset)
            self.program = params.get("audio_service_id", self.program)
            if "secondary_mod" in params:
                self.decoder = params["secondary_mod"] or None
            if params.keys() & {"mod", "secondary_mod", "offset_freq", "audio_service_id"}:
                self.changed.set()

    @property
    def hz(self):
        return PROFILES[self.profile][1] + self.offset

    def level(self):
        near = [dB for _, f, dB in PROFILES[self.profile][5] if abs(f - self.hz) < 6000]
        return (max(near) + 1.5 * math.sin(time.monotonic() * 2) if near else NOISE_DB + 4) + random.uniform(-0.6, 0.6)

    async def stream(self):
        """Waterfall, audio and signal level."""
        tick, phase = 0, 0
        begin = asyncio.get_running_loop().time()
        while True:
            lines = self.server.waterfalls[self.profile]
            self.frame(2, lines[tick % len(lines)])
            if self.running and self.mode != "empty":
                stereo_hd = self.mode in ("hdr", "bcfm")
                hd = stereo_hd or self.mode == "wfm"
                rate, channels = (self.hd_rate if hd else self.rate), (2 if stereo_hd else 1)
                count = rate // LINES_PER_SECOND
                if self.server.tone:
                    note = (440, 554, 659, 554)[tick // LINES_PER_SECOND % 4]
                    samples = []
                    for i in range(count):
                        phase += 2 * math.pi * note / rate
                        samples += [int(4000 * math.sin(phase))] * channels
                    body = struct.pack(f"<{len(samples)}h", *samples)
                else:
                    body = bytes(count * channels * 2)
                self.frame(2, bytes([6 if stereo_hd else 4 if hd else 2]) + body)
            if tick % 6 == 0:
                self.send("smeter", 10 ** (self.level() / 10))
            await self.writer.drain()
            tick += 1
            await asyncio.sleep(max(0, begin + tick / LINES_PER_SECOND - asyncio.get_running_loop().time()))

    async def decode(self):
        """Metadata and messages that suit the current mode."""
        while True:
            self.changed.clear()
            work = asyncio.create_task(self.decode_mode())
            await self.changed.wait()
            work.cancel()
            await asyncio.sleep(0.3)  # let a retune finish

    async def decode_mode(self):
        if self.decoder in PACKETS:
            await asyncio.sleep(1)
            index, choices = 0, PACKETS[self.decoder]
            while True:
                packet = {"mode": {"packet": "APRS", "acars": "ACARS", "meshtastic": "Meshtastic"}[self.decoder],
                          "freq": self.hz, **choices[index % len(choices)]}
                self.send("secondary_demod", packet)
                index += 1
                await asyncio.sleep(1 if index < len(choices) else 20)
        elif self.mode == "hdr" and abs(self.hz - 98_500_000) < 1000:
            await asyncio.sleep(1)
            services = [{"id": 0, "name": "Main"}, {"id": 1, "name": "Jazz"}, {"id": 2, "name": "Talk"}]
            common = {"mode": "HDR", "frequency": self.hz, "program": self.program}
            self.send("metadata", {**common, **SONG, "audio_services": services})
            self.send("metadata", {**common, "image": 1, "file": "demo.png", "data": self.server.art})
        elif self.mode == "bcfm" and abs(self.hz - 98_500_000) < 1000:
            self.send("metadata", {"mode": "WFM", "ps": "DEMO FM", "pi": "0000", "prog_type": "Alternative",
                                   "radiotext": "Signals at Dusk - The Example Band"})
        elif self.mode == "dmr" and abs(self.hz - 444_100_000) < 1000:
            index = 0
            while True:
                slot, radio_id, call, name, group = DMR_CALLS[index % len(DMR_CALLS)]
                self.send("metadata", {"protocol": "DMR", "slot": slot, "sync": "voice", "type": "group",
                                       "source": radio_id, "target": str(group),
                                       "additional": {"callsign": call, "fname": name}})
                index += 1
                await asyncio.sleep(1 if index < len(DMR_CALLS) else 12)


class Server:
    def __init__(self, tone):
        self.tone = tone
        self.art = base64.b64encode(png()).decode()
        self.waterfalls = {profile: make_waterfall(profile) for profile in PROFILES}

    async def accept(self, reader, writer):
        try:
            await Client(reader, writer, self).run()
        except (asyncio.IncompleteReadError, asyncio.LimitOverrunError, ConnectionError):
            pass
        finally:
            writer.close()


async def main():
    parser = argparse.ArgumentParser(description="A pretend OpenWebRX+ receiver.")
    parser.add_argument("--host", default="127.0.0.1", help="address to listen on (default: this computer only)")
    parser.add_argument("--port", type=int, default=8073)
    parser.add_argument("--tone", action="store_true", help="play notes instead of silence")
    options = parser.parse_args()
    print("Preparing the waterfall…", flush=True)
    server = await asyncio.start_server(Server(options.tone).accept, options.host, options.port)
    print(f"Demo receiver on {options.host}:{options.port}", flush=True)
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
