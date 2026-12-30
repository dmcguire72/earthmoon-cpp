#!/usr/bin/env python3
import re
import urllib.request

GENERIC = "https://naif.jpl.nasa.gov/pub/naif/generic_kernels/"
FILES = [
    "lsk/naif0012.tls",
    "pck/pck00011.tpc",
    "spk/planets/de440s.bsp",
    "pck/moon_pa_de440_200625.bpc",
    "fk/satellites/moon_de440_250416.tf",
]

EARTH_PATTERN = r"earth_1962_\d{6}_\d{4}_combined\.bpc"
EARTH_NAME = "earth_combined.bpc"

def fetch(folder, download):
    folder.mkdir(parents=True, exist_ok=True)
    for name in FILES:
        download(GENERIC + name, folder)
    earth = folder / EARTH_NAME
    if earth.exists():
        return
    listing = GENERIC + "pck/"
    request = urllib.request.Request(listing, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(request, timeout=120) as response:
        names = sorted(set(re.findall(EARTH_PATTERN, response.read().decode("utf-8", "replace"))))
    if not names:
        raise OSError(f"no Earth orientation kernel listed at {listing}")
    download(listing + names[-1], folder).replace(earth)
