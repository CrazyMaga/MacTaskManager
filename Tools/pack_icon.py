from pathlib import Path
from struct import pack
import sys


def chunk(code, data):
    return code.encode("ascii") + pack(">I", len(data) + 8) + data


source, destination = map(Path, sys.argv[1:])
sizes = {
    "icp4": "16x16", "ic11": "16x16@2x", "icp5": "32x32", "ic12": "32x32@2x",
    "ic07": "128x128", "ic13": "128x128@2x", "ic08": "256x256", "ic14": "256x256@2x",
    "ic09": "512x512", "ic10": "512x512@2x",
}
images = [chunk(key, (source / f"icon_{size}.png").read_bytes()) for key, size in sizes.items()]
destination.write_bytes(chunk("icns", b"".join(images)))
