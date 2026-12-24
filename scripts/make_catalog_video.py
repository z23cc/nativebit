"""Render the catalog's silent, original sunrise with FFmpeg and no source assets."""
import math
from pathlib import Path
import subprocess

output = Path(__file__).resolve().parents[1] / "apps/catalog/sunrise.mp4"
w, h = 320, 180
with subprocess.Popen([
    "ffmpeg", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24",
    "-s", f"{w}x{h}", "-r", "24", "-i", "-", "-an", "-c:v", "libx264",
    "-crf", "23", "-pix_fmt", "yuv420p", "-movflags", "+faststart", "-y", str(output),
], stdin=subprocess.PIPE) as encoder:
    background = bytearray()
    ridges = [(110 + 10 * math.sin(x / 38) + 4 * math.sin(x / 13),
               128 + 14 * math.cos(x / 43), 157 + 10 * math.sin(x / 54)) for x in range(w)]
    for y in range(h):
        sky = (246, 178 + y // 3, 122 + y // 2)
        for a, b, c in ridges:
            background.extend((35, 72, 92) if y >= c else (71, 100, 116) if y >= b
                              else (165, 142, 130) if y >= a else sky)
    for n in range(96):
        frame = background.copy()
        t = (1 - math.cos(n * math.pi / 95)) / 2
        cx, cy = int(126 + 94 * t), int(121 - 75 * t)
        for y in range(cy - 21, cy + 22):
            for x in range(cx - 21, cx + 22):
                if y < ridges[x][0] and (x - cx)**2 + (y - cy)**2 <= 441:
                    pos = (y*w+x)*3
                    frame[pos:pos+3] = bytes((255, 246, 201))
        encoder.stdin.write(frame)
    encoder.stdin.close()
    if encoder.wait():
        raise SystemExit("FFmpeg failed")
