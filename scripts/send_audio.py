"""Plays the part of the broadcast extension: sends a 16 kHz mono WAV to the app in real time."""
import socket
import struct
import sys
import time
import wave

PORT = 47821  # LinkConfig.port
CHUNK = 1600  # 0.1 s


def packet(kind: int, payload: bytes) -> bytes:
    return b"LSB1" + struct.pack("<BI", kind, len(payload)) + payload


with wave.open(sys.argv[1]) as wav, socket.create_connection(("127.0.0.1", PORT), timeout=5) as link:
    assert (wav.getframerate(), wav.getnchannels(), wav.getsampwidth()) == (16000, 1, 2)
    link.sendall(packet(2, b"smoke test"))
    start = time.monotonic()
    sent = 0
    while pcm := wav.readframes(CHUNK):
        # CLOCK_UPTIME_RAW is the same clock the app uses to measure latency.
        uptime = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
        link.sendall(packet(1, struct.pack("<Q", uptime) + pcm))
        sent += CHUNK
        time.sleep(max(0, start + sent / 16000 - time.monotonic()))
print(f"sent {sent / 16000:.1f} s of audio")
