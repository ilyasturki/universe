import os
import subprocess

from hook import log

LONG_EDGE = 1568


# An endpoint takes its images inside the request: a 4K PNG shot goes in as a JPEG of the same long edge as the frames.
def as_jpeg(src, dst, long_edge=LONG_EDGE, quality=5):
    cmd = [
        "ffmpeg",
        "-hide_banner",
        "-loglevel",
        "error",
        "-y",
        "-i",
        src,
        "-frames:v",
        "1",
        "-an",
        "-update",
        "1",
        "-vf",
        f"scale='min({long_edge},iw)':-2",
        "-q:v",
        str(quality),
        dst,
    ]
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=120, check=False)
    except (OSError, subprocess.TimeoutExpired) as e:
        log(f"jpeg encode of {os.path.basename(src)} failed: {e}")
        return None
    if r.returncode != 0 or not os.path.exists(dst) or os.path.getsize(dst) == 0:
        log(f"jpeg encode of {os.path.basename(src)} failed: {(r.stderr or '').strip()[-200:]}")
        return None
    return dst
