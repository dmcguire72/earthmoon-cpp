#!/usr/bin/env python3
import argparse
import datetime
import json
import re
import shutil
import ssl
import sys
import urllib.request
from pathlib import Path
from urllib.parse import quote

try:
    import certifi
    import imagecodecs
    import numpy as np
    import OpenEXR
    import tifffile
    from PIL import Image
except ImportError:
    sys.exit(
        f'error: run "{sys.executable}" -m pip install '
        'numpy pillow OpenEXR tifffile imagecodecs certifi'
    )

import kernels
import stars

Image.MAX_IMAGE_PIXELS = None
SSL_CONTEXT = ssl.create_default_context(cafile=certifi.where())

EO = "https://assets.science.nasa.gov/content/dam/science/esd/eo/images/"
SVS = "https://svs.gsfc.nasa.gov/vis/a000000/"
DAY_2K = EO + "bmng/bmng-topography/december/world.topo.200412.3x5400x2700_geo.tif"
DAY_8K = EO + "bmng/bmng-topography/december/world.topo.200412.3x21600x10800.jpg"
NIGHT = EO + "imagerecords/144000/144898/BlackMarble_2016_3km_geo.tif"
CLOUD_ITEM = "VE-IMG-2432"
ELEVATION = "https://www.ngdc.noaa.gov/mgg/global/relief/ETOPO2022/data/60s/60s_surface_elev_gtif/ETOPO_2022_v1_60s_N90W180_surface.tif"
MOON_COLOR = "https://assets.science.nasa.gov/content/dam/science/cds/svs/a000000/a004700/a004720/lroc_color_16bit_srgb_{}.tif"
MOON_HEIGHT = "https://imbrium.mit.edu/DATA/LOLA_GDR/CYLINDRICAL/IMG/LDEM_{}.IMG"
MILKY_WAY = SVS + "a004800/a004851/milkyway_2020_8k_gal.exr"
# Solar System Scope, CC BY 4.0
MERCURY = "https://www.solarsystemscope.com/textures/download/{}_mercury.jpg"
# MESSENGER stereo elevation model, 64 pixels per degree (USGS Astrogeology)
MERCURY_HEIGHT = "https://planetarymaps.usgs.gov/mosaic/Mercury_Messenger_USGS_DEM_Global_665m_v2.tif"
# Solar System Scope, CC BY 4.0
MARS = "https://www.solarsystemscope.com/textures/download/{}_mars.jpg"
# MGS MOLA gridded topography above the areoid, 16 and 32 pixels per degree
MARS_HEIGHT = "https://pds-geosciences.wustl.edu/mgs/urn-nasa-pds-mgs_mola_topography_derived/{}/megt90n000{}.img"
MARS_ALBEDO = (0.26, 0.12, 0.055)
# Hubble OPAL global map of Jupiter, December 2025 (CC BY 4.0)
JUPITER_FILTERS = (("f631n", 0.00383), ("f502n", 0.00386), ("f467m", 0.00376))
JUPITER_MAP_MAX = 1.5
JUPITER = ("https://archive.stsci.edu/missions/hlsp/opal/cycle32/jupiter/"
           "hlsp_opal_hst_wfc3-uvis_jupiter-2025a_{}_v1_globalmap.fits")

# Hubble OPAL global map of Saturn, August 2025 (CC BY 4.0)
SATURN_FILTERS = ("F631N", "F502N", "F467M")
SATURN_MAP_MAX = 1.2
SATURN_BASE = "https://archive.stsci.edu/missions/hlsp/opal/cycle32/saturn/"
SATURN = SATURN_BASE + "hlsp_opal_hst_wfc3-uvis_saturn-2025a_{}_v1_globalmap.fits"
SATURN_README = SATURN_BASE + "hlsp_opal_hst_wfc3-uvis_saturn-2025_all_v1_readme.txt"
# Cassini UVIS stellar occultation of beta Centauri, 2008 (NASA PDS)
# Hubble OPAL global map of Uranus, October 2025 (CC BY 4.0)
URANUS = ("https://archive.stsci.edu/missions/hlsp/opal/cycle33/uranus/"
          "hlsp_opal_hst_wfc3-uvis_uranus-2025a_{}_v1_globalmap.fits")
URANUS_FILTERS = (("f657n", 0.30, 0.80), ("f547m", 0.48, 0.90), ("f467m", 0.60, 0.90))
URANUS_MAP_MAX = 1.2
# Hubble OPAL global map of Neptune, 2026 (CC BY 4.0)
NEPTUNE = ("https://archive.stsci.edu/missions/hlsp/opal/cycle33/neptune/"
           "hlsp_opal_hst_wfc3-uvis_neptune-2026a_{}_v1_globalmap.fits")
NEPTUNE_FILTERS = (("f657n", 0.24, 0.80), ("f547m", 0.44, 0.90), ("f467m", 0.56, 0.90))
NEPTUNE_MAP_MAX = 1.2
RING_PROFILE = ("https://pds-rings.seti.org/holdings/volumes/COUVIS_8xxx/COUVIS_8001/data/"
                "UVIS_HSP_2008_202_BETCEN_I_TAU01KM.TAB")
RING_INNER_KM, RING_OUTER_KM = 74500.0, 141000.0
RING_TAU_MAX = 6.0
RING_TEXELS = 8192
RING_ALBEDO = (
    (74500, (0.24, 0.21, 0.18)), (90000, (0.28, 0.25, 0.20)), (92500, (0.55, 0.45, 0.32)),
    (99000, (0.72, 0.62, 0.45)), (104000, (0.75, 0.66, 0.50)), (117400, (0.70, 0.61, 0.46)),
    (117800, (0.33, 0.30, 0.25)), (121800, (0.35, 0.32, 0.27)), (122400, (0.62, 0.55, 0.43)),
    (136800, (0.60, 0.54, 0.44)), (139500, (0.50, 0.46, 0.40)), (141000, (0.50, 0.46, 0.40)))

SDO = "https://sdo.gsfc.nasa.gov/assets/img/browse/"
SUN_DATES = [datetime.date(2024, 5, day) for day in (3, 9, 16, 23)]
PROMINENCE_HEIGHT = 0.25

def open_rgb_image(source: Path) -> Image.Image:
    if source.suffix.lower() in (".tif", ".tiff"):
        arr = tifffile.imread(str(source))[..., :3]
        if arr.dtype != np.uint8:
            scale = 65535.0 if arr.dtype == np.uint16 else 255.0
            arr = np.clip(arr.astype(np.float32) * (255.0 / scale) + 0.5, 0, 255).astype(np.uint8)
        return Image.fromarray(arr, mode="RGB")
    with Image.open(source) as image:
        return image.convert("RGB")

def moon_color(source: Path, size: tuple) -> Image.Image:
    arr = tifffile.imread(str(source))[..., :3]
    scale = 65535.0 if arr.dtype == np.uint16 else 255.0
    srgb = np.clip(arr.astype(np.float32) / scale, 0.0, 1.0)
    if (srgb.shape[1], srgb.shape[0]) != size:
        linear = np.where(srgb <= 0.04045, srgb / 12.92, np.power((srgb + 0.055) / 1.055, 2.4))
        linear = np.stack([
            np.asarray(Image.fromarray(linear[..., c]).resize(size, Image.LANCZOS), np.float32)
            for c in range(3)
        ], axis=-1)
        linear = np.clip(linear, 0.0, 1.0)
        srgb = np.where(linear <= 0.0031308, linear * 12.92,
                        1.055 * np.power(linear, 1.0 / 2.4) - 0.055)
    out = srgb * 255.0 + (np.random.default_rng(0).random(srgb.shape, np.float32) - 0.5)
    return Image.fromarray(np.clip(out + 0.5, 0, 255).astype(np.uint8))

def download(url: str, cache: Path) -> Path:
    path = cache / url.rsplit("/", 1)[1]
    if path.exists():
        return path
    print(f"downloading {path.name} ...", flush=True)
    partial = path.with_name(path.name + ".download")
    request = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
    try:
        with urllib.request.urlopen(request, timeout=120, context=SSL_CONTEXT) as response, open(partial, "wb") as out:
            shutil.copyfileobj(response, out)
            expected = response.headers.get("Content-Length")
        if expected and partial.stat().st_size != int(expected):
            raise OSError(f"incomplete download of {path.name}")
        partial.replace(path)
    except OSError as error:
        raise OSError(f"{error}\n  while downloading {url}") from error
    finally:
        partial.unlink(missing_ok=True)
    return path

def download_clouds(cache: Path) -> Path:
    listing = download(f"https://archive.org/metadata/{CLOUD_ITEM}", cache)
    files = json.loads(listing.read_text(encoding="utf-8")).get("files", [])
    images = [f for f in files
              if "cloud" in f["name"].lower()
              and f["name"].lower().endswith((".tif", ".tiff", ".jpg", ".png"))
              and "thumb" not in f["name"].lower()]
    if not images:
        listing.unlink()
        names = ", ".join(f["name"] for f in files) or "none"
        raise OSError(f"no cloud image in {CLOUD_ITEM}; files listed: {names}")
    best = max(images, key=lambda f: int(f.get("size", 0)))["name"]
    return download(f"https://archive.org/download/{CLOUD_ITEM}/{quote(best)}", cache)

def download_sdo(date: datetime.date, pixels: int, product: str, cache: Path) -> Path:
    pattern = rf"{date:%Y%m%d}_\d{{6}}_{pixels}_{product}\.jpg"
    cached = sorted(p for p in cache.glob(f"{date:%Y%m%d}_*.jpg") if re.fullmatch(pattern, p.name))
    if cached:
        return cached[0]
    url = f"{SDO}{date:%Y/%m/%d}/"
    request = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
    try:
        with urllib.request.urlopen(request, timeout=120, context=SSL_CONTEXT) as response:
            index = response.read().decode("utf-8", "replace")
    except OSError as error:
        raise OSError(f"{error}\n  while listing {url}") from error
    names = sorted(re.findall(pattern, index))
    if not names:
        raise OSError(f"no {pixels}px {product} image listed at {url}")
    return download(url + names[0], cache)

def solar_ephemeris(date: datetime.date) -> tuple:
    jd = date.toordinal() + 1721424.5
    t = (jd - 2451545.0) / 36525.0
    anomaly = np.radians(357.52911 + 35999.05029 * t)
    longitude = np.radians(280.46646 + 36000.76983 * t + 1.914602 * np.sin(anomaly)
                           + 0.019993 * np.sin(2 * anomaly) - 0.00569)
    inclination = np.radians(7.25)
    x = longitude - np.radians(73.6667 + 1.3958333 * (jd - 2396758.0) / 36525.0)
    theta = np.radians((jd - 2398220.0) * 360.0 / 25.38)
    eta = np.arctan2(-np.sin(x) * np.cos(inclination), -np.cos(x))
    return float((eta - theta) % (2 * np.pi)), float(np.arcsin(np.sin(x) * np.sin(inclination)))

def solar_disk(image: np.ndarray, caption_height: int) -> tuple:
    mask = image[: image.shape[0] - caption_height] > 0.15 * np.percentile(image, 90)
    rows, cols = np.nonzero(mask)
    if rows.size < image.size // 10:
        raise RuntimeError("no solar disk found in the SDO intensity image")
    return float(cols.mean()), float(rows.mean()), float(np.sqrt(rows.size / np.pi))

def sample(image: np.ndarray, x: np.ndarray, y: np.ndarray) -> np.ndarray:
    x = np.clip(x, 0, image.shape[1] - 1.001)
    y = np.clip(y, 0, image.shape[0] - 1.001)
    x0, y0 = x.astype(np.int32), y.astype(np.int32)
    fx, fy = x - x0, y - y0
    top = image[y0, x0] * (1 - fx) + image[y0, x0 + 1] * fx
    bottom = image[y0 + 1, x0] * (1 - fx) + image[y0 + 1, x0 + 1] * fx
    return top * (1 - fy) + bottom * fy

def sun_textures(cache: Path, pixels: int, size: tuple) -> tuple:
    cols, rows = size
    lon = ((np.arange(cols, dtype=np.float32) + 0.5) / cols * 2 * np.pi)[None, :]
    lat = ((0.5 - (np.arange(rows, dtype=np.float32) + 0.5) / rows) * np.pi)[:, None]
    total = np.zeros((rows, cols), np.float32)
    weight = np.zeros((rows, cols), np.float32)

    bands, heights, slices = 512, 64, 8
    band_lat = np.linspace(-np.pi / 2, np.pi / 2, bands, dtype=np.float32)[None, :]
    band_r = 1.0 + np.linspace(0.004, PROMINENCE_HEIGHT, heights, dtype=np.float32)[:, None]
    limbs = []

    for date in SUN_DATES:
        l0, b0 = solar_ephemeris(date)
        with Image.open(download_sdo(date, pixels, "HMIIF", cache)) as source:
            disk = np.asarray(source.convert("L"), np.float32)
        hmi_cap_h = int(np.ceil(disk.shape[0] * (66.0 / 2048.0)))
        cap_w = int(np.ceil(disk.shape[1] * 0.55))
        cx, cy, radius = solar_disk(disk, hmi_cap_h)
        inner = disk[int(cy - radius / 3): int(cy + radius / 3), int(cx - radius / 3): int(cx + radius / 3)]
        disk = disk / float(np.median(inner))

        delta = lon - np.float32(l0)
        x = np.cos(lat) * np.sin(delta)
        y = np.sin(lat) * np.cos(b0) - np.cos(lat) * np.cos(delta) * np.sin(b0)
        mu = np.sin(lat) * np.sin(b0) + np.cos(lat) * np.cos(delta) * np.cos(b0)
        sx = cx + x * radius
        sy = cy - y * radius
        in_caption = (sy >= disk.shape[0] - hmi_cap_h - 1) & (sx <= cap_w + 1)

        w = np.clip((mu - 0.2) / 0.8, 0, 1) * np.maximum(np.cos(delta), 0) ** 16
        w = np.where(in_caption, np.float32(0.0), w)
        total += w * sample(disk, sx, sy)
        weight += w

        with Image.open(download_sdo(date, pixels, "0304", cache)) as source:
            euv = np.asarray(source.convert("RGB"), np.float32)[..., 0]
        euv_cap_h = int(np.ceil(euv.shape[0] * (120.0 / 2048.0)))
        euv_cap_w = int(np.ceil(euv.shape[1] * 0.55))
        euv[-euv_cap_h:, :euv_cap_w] = 0.0

        limb_radius = radius * euv.shape[1] / disk.shape[1] * (0.504 / 0.600)
        for side in (1.0, -1.0):
            px = euv.shape[1] / 2 + side * np.cos(band_lat) * band_r * limb_radius
            py = euv.shape[0] / 2 - np.sin(band_lat) * band_r * limb_radius
            strip = sample(euv, px, py)
            strip = np.clip((strip - np.percentile(strip[-8:], 70) - 6.0) / 150.0, 0, 1)
            limbs.append(((l0 + side * np.pi / 2) % (2 * np.pi), strip))

    trust = np.clip(weight / 0.02, 0, 1)
    surface = total / np.maximum(weight, 1e-6) * trust + (1 - trust)
    surface_image = Image.fromarray(np.clip(surface * 200.0 + 0.5, 0, 255).astype(np.uint8))

    limbs.sort(key=lambda limb: limb[0])
    atlas = np.concatenate([strip for _, strip in limbs[:slices]], axis=0)
    return surface_image, Image.fromarray((atlas * 255.0 + 0.5).astype(np.uint8))

def fetch_sun(root: Path, cache: Path, size: str) -> None:
    folder = root / size
    surface = folder / f"{size}_sun.png"
    prominence = folder / f"{size}_sun_prominence.png"
    if surface.exists() and prominence.exists():
        return
    folder.mkdir(parents=True, exist_ok=True)
    big = size == "8k"
    images = sun_textures(cache, 4096 if big else 2048, (4096, 2048) if big else (2048, 1024))
    for path, image in zip((surface, prominence), images):
        print(f"writing {path.name} ...", flush=True)
        save(image, path)

def save(image: Image.Image, path: Path) -> None:
    partial = path.with_name(path.name + ".partial")
    image.save(partial, format=path.suffix.lstrip(".").upper())
    partial.replace(path)

def resized(source: Path, size: tuple, mode: str) -> Image.Image:
    if mode == "RGB":
        return open_rgb_image(source).resize(size, Image.LANCZOS)
    with Image.open(source) as image:
        return image.convert(mode).resize(size, Image.LANCZOS)

def night_lights(source: Path, size: tuple) -> Image.Image:
    rgb = np.asarray(resized(source, size, "RGB"), np.float32)
    mask = np.clip((rgb[..., 0] - 0.6 * rgb[..., 2] - 10.0) / 60.0, 0.0, 1.0)
    return Image.fromarray((rgb * mask[..., None] + 0.5).astype(np.uint8))

def normal_map(height_m: np.ndarray, radius_m: float, exaggeration: float) -> Image.Image:
    rows, cols = height_m.shape
    lat = (0.5 - (np.arange(rows, dtype=np.float32) + 0.5) / rows) * np.pi
    step = np.float32(np.pi * radius_m / rows)
    east = (np.roll(height_m, -1, 1) - np.roll(height_m, 1, 1)) / (2 * step)
    east /= np.maximum(np.cos(lat), 0.05)[:, None]
    south = np.gradient(height_m, axis=0) / step
    nx, ny = -east * exaggeration, -south * exaggeration
    length = np.sqrt(nx * nx + ny * ny + 1.0)
    rgb = np.stack([nx / length, ny / length, 1.0 / length], axis=-1)
    return Image.fromarray((rgb * 127.0 + 128.5).astype(np.uint8))

def earth_height(source: Path, size: tuple) -> np.ndarray:
    raw = np.nan_to_num(tifffile.imread(str(source)).astype(np.float32), nan=0.0)
    return np.array(Image.fromarray(raw, mode="F").resize(size, Image.BILINEAR), np.float32)

def moon_height(source: Path, size: tuple, shape: tuple) -> np.ndarray:
    rows, cols = shape
    expected_bytes = rows * cols * 2
    actual_bytes = source.stat().st_size
    if actual_bytes != expected_bytes:
        head = source.read_bytes()[:16]
        raise RuntimeError(
            f"{source.name} is {actual_bytes} bytes, expected {expected_bytes} "
            f"(header={head!r})"
        )
    raw = np.fromfile(source, dtype="<i2").reshape(rows, cols).astype(np.float32)
    raw = np.roll(raw, cols // 2, axis=1)
    if float(raw.max() - raw.min()) == 0.0:
        raise RuntimeError(f"moon heightmap {source} is constant: {raw.flat[0]}")
    out = np.asarray(Image.fromarray(raw, mode="F").resize(size, Image.BILINEAR), np.float32)
    if float(out.max() - out.min()) == 0.0:
        raise RuntimeError(
            f"moon heightmap collapsed during resize: raw={raw.min()}..{raw.max()}"
        )
    return out

def mercury_height(source: Path, size: tuple) -> np.ndarray:
    raw = tifffile.imread(str(source))
    height = raw.astype(np.float32) * 0.5
    height[raw == -32768] = 0.0
    height = np.roll(height, height.shape[1] // 2, axis=1)
    return np.array(Image.fromarray(height, mode="F").resize(size, Image.BILINEAR), np.float32)

def fetch(root: Path, cache: Path, size: str) -> None:
    folder = root / size
    folder.mkdir(parents=True, exist_ok=True)
    big = size == "8k"
    dims = (8192, 4096) if big else (2048, 1024)

    def build(stem, make):
        path = folder / f"{size}_{stem}.png"
        if not path.exists():
            image = make()
            print(f"writing {path.name} ...", flush=True)
            save(image, path)

    cached_day = None
    def day():
        nonlocal cached_day
        if cached_day is None:
            cached_day = resized(download(DAY_8K if big else DAY_2K, cache), dims, "RGB")
        return cached_day

    cached_elev = None
    def elevation():
        nonlocal cached_elev
        if cached_elev is None:
            metres = earth_height(download(ELEVATION, cache), dims)
            metres[metres < 1.0] = 0.0
            cached_elev = metres
        return cached_elev

    def water():
        rgb = np.asarray(day(), np.int16)
        mask = (elevation() == 0.0) & (rgb[..., 2] > rgb[..., 0])
        return Image.fromarray(mask.astype(np.uint8) * 255)

    build("earth_day", day)
    build("earth_night", lambda: night_lights(download(NIGHT, cache), dims))
    build("earth_clouds", lambda: resized(download_clouds(cache), dims, "L"))
    build("earth_water", water)
    build("earth_normal", lambda: normal_map(
        elevation(), 6371000.0, 12.0 if big else 20.0))
    build("moon", lambda: moon_color(
        download(MOON_COLOR.format("8k" if big else "4k"), cache), dims))
    build("moon_normal", lambda: normal_map(
        moon_height(
            download(MOON_HEIGHT.format(64 if big else 16), cache),
            dims,
            (11520, 23040) if big else (2880, 5760),
        ) * 0.5,
        1737400.0, 3.0 if big else 4.0))

def fetch_mercury(root: Path, cache: Path, size: str) -> None:
    folder = root / size
    folder.mkdir(parents=True, exist_ok=True)
    big = size == "8k"
    dims = (8192, 4096) if big else (2048, 1024)

    color = folder / f"{size}_mercury.png"
    if not color.exists():
        image = resized(download(MERCURY.format(size), cache), dims, "RGB")
        print(f"writing {color.name} ...", flush=True)
        save(image, color)

    normal = folder / f"{size}_mercury_normal.png"
    if not normal.exists():
        height = mercury_height(download(MERCURY_HEIGHT, cache), dims)
        image = normal_map(height, 2439400.0, 3.0 if big else 4.0)
        print(f"writing {normal.name} ...", flush=True)
        save(image, normal)

def mars_color(source: Path, size: tuple) -> Image.Image:
    srgb = np.asarray(resized(source, size, "RGB"), np.float32) / 255.0
    linear = np.where(srgb <= 0.04045, srgb / 12.92, np.power((srgb + 0.055) / 1.055, 2.4))
    rows = linear.shape[0]
    area = np.cos((0.5 - (np.arange(rows) + 0.5) / rows) * np.pi)
    mean = (linear.mean(axis=1) * area[:, None]).sum(axis=0) / area.sum()
    linear = np.clip(linear * (np.array(MARS_ALBEDO) / mean).astype(np.float32), 0.0, 1.0)
    srgb = np.where(linear <= 0.0031308, linear * 12.92, 1.055 * np.power(linear, 1.0 / 2.4) - 0.055)
    out = srgb * 255.0 + (np.random.default_rng(0).random(srgb.shape, np.float32) - 0.5)
    return Image.fromarray(np.clip(out + 0.5, 0, 255).astype(np.uint8))

def mars_height(source: Path, size: tuple, shape: tuple) -> np.ndarray:
    rows, cols = shape
    if source.stat().st_size != rows * cols * 2:
        raise RuntimeError(f"{source.name} is {source.stat().st_size} bytes, expected {rows * cols * 2}")
    raw = np.fromfile(source, dtype=">i2").reshape(rows, cols).astype(np.float32)
    raw = np.roll(raw, cols // 2, axis=1)
    return np.array(Image.fromarray(raw, mode="F").resize(size, Image.BILINEAR), np.float32)

def fetch_mars(root: Path, cache: Path, size: str) -> None:
    folder = root / size
    folder.mkdir(parents=True, exist_ok=True)
    big = size == "8k"
    dims = (8192, 4096) if big else (2048, 1024)

    color = folder / f"{size}_mars.png"
    if not color.exists():
        image = mars_color(download(MARS.format(size), cache), dims)
        print(f"writing {color.name} ...", flush=True)
        save(image, color)

    normal = folder / f"{size}_mars_normal.png"
    if not normal.exists():
        url = MARS_HEIGHT.format(*(("meg032", "fb") if big else ("meg016", "eb")))
        height = mars_height(download(url, cache), dims, (5760, 11520) if big else (2880, 5760))
        rgb = np.array(normal_map(height, 3389500.0, 3.0 if big else 4.0))
        rgb[..., 2] = np.clip((height + 9000.0) / 31000.0 * 255.0 + 0.5, 0, 255).astype(np.uint8)
        print(f"writing {normal.name} ...", flush=True)
        save(Image.fromarray(rgb), normal)

def read_fits_image(source: Path) -> np.ndarray:
    with open(source, "rb") as stream:
        while True:
            header = {}
            while "END" not in header:
                block = stream.read(2880)
                if len(block) < 2880:
                    raise RuntimeError(f"no 2-D image in {source.name}; delete it and rebuild")
                for i in range(0, 2880, 80):
                    card = block[i:i + 80].decode("ascii", "replace")
                    header[card[:8].strip()] = card[10:].split("/")[0].strip()
                    if card[:8].strip() == "END":
                        break
            bits, axes = int(header["BITPIX"]), int(header.get("NAXIS", 0))
            shape = [int(header[f"NAXIS{n}"]) for n in range(axes, 0, -1)]
            count = int(np.prod(shape)) if axes else 0
            size = count * abs(bits) // 8
            if axes >= 2 and all(n == 1 for n in shape[:-2]):
                kind = {8: ">u1", 16: ">i2", 32: ">i4", -32: ">f4", -64: ">f8"}[bits]
                data = stream.read(size)
                if len(data) != size:
                    raise RuntimeError(f"{source.name} is truncated; delete it and rebuild")
                image = np.frombuffer(data, kind).reshape(shape[-2:]).astype(np.float32)
                image = image * float(header.get("BSCALE", 1)) + float(header.get("BZERO", 0))
                return image[::-1] if float(header.get("CDELT2", -1)) > 0 else image
            stream.seek((size + 2879) // 2880 * 2880, 1)

def fill_gaps(image: np.ndarray) -> np.ndarray:
    rows, cols = image.shape
    if rows < cols // 2:
        pad = (cols // 2 - rows) // 2
        image = np.pad(image, ((pad, cols // 2 - rows - pad), (0, 0)))
    out = np.where(np.isfinite(image) & (image > 0), image, np.nan)
    margin = round(out.shape[0] * (90.0 - 79.9) / 180.0)
    out[:margin] = np.nan
    out[-margin:] = np.nan
    seen = np.isfinite(out).mean(axis=1)
    x = np.arange(cols)
    for row in np.nonzero(seen > 0.5)[0]:
        good = np.isfinite(out[row])
        out[row] = np.interp(x, x[good], out[row, good], period=cols)
    valid = np.nonzero(seen > 0.5)[0]
    if valid.size < out.shape[0] // 2:
        raise RuntimeError("the Jupiter map is mostly empty")
    for edge, step in ((valid[0], -1), (valid[-1], 1)):
        row, distance = edge + step, 1
        mean = out[edge].mean()
        while 0 <= row < out.shape[0]:
            blend = min(distance / (cols / 72), 1.0)
            out[row] = out[edge] * (1 - blend) + mean * blend
            row, distance = row + step, distance + 1
    return out.astype(np.float32)

def red_spot_column(red: np.ndarray, blue: np.ndarray) -> int:
    rows, cols = red.shape
    top, bottom = int((90 + 16) / 180 * rows), int((90 + 29) / 180 * rows)
    ratio = red[top:bottom] / np.maximum(blue[top:bottom], 0.02)
    high, wide = round(rows * 8 / 180), round(cols * 12 / 360)
    down = np.stack([ratio[i:i + high].mean(axis=0) for i in range(ratio.shape[0] - high)])
    total = np.cumsum(np.pad(down, ((0, 0), (wide // 2, wide - wide // 2)), mode="wrap"), axis=1)
    score = total[:, wide:] - total[:, :-wide]
    return int(np.unravel_index(np.argmax(score), score.shape)[1])

def fetch_jupiter(root: Path, cache: Path, size: str) -> None:
    folder = root / size
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / f"{size}_jupiter.png"
    if path.exists():
        return
    red, green, blue = (fill_gaps(read_fits_image(download(JUPITER.format(name), cache)) * factor)
                        for name, factor in JUPITER_FILTERS)
    linear = np.stack([red, green, blue], axis=-1)
    spot = red_spot_column(red, blue)
    print(f"Great Red Spot found at {360 - (spot + 0.5) * 360 / red.shape[1]:.1f} deg W (System III)", flush=True)
    linear = np.roll(linear, linear.shape[1] // 2 - spot, axis=1)
    if size == "2k":
        linear = np.stack([np.asarray(Image.fromarray(linear[..., c]).resize((2048, 1024), Image.LANCZOS))
                           for c in range(3)], axis=-1)
    linear = np.clip(linear / JUPITER_MAP_MAX, 0.0, 1.0)
    srgb = np.where(linear <= 0.0031308, linear * 12.92, 1.055 * np.power(linear, 1.0 / 2.4) - 0.055)
    out = srgb * 255.0 + (np.random.default_rng(0).random(srgb.shape, np.float32) - 0.5)
    print(f"writing {path.name} ...", flush=True)
    save(Image.fromarray(np.clip(out + 0.5, 0, 255).astype(np.uint8)), path)

def saturn_readme(source: Path) -> tuple:
    rows = {}
    for line in source.read_text(encoding="utf-8", errors="replace").splitlines():
        parts = line.split()
        if len(parts) >= 3 and parts[0].upper() in SATURN_FILTERS:
            try:
                rows.setdefault(parts[0].upper(), (float(parts[1]), float(parts[2])))
            except ValueError:
                pass
    if len(rows) != len(SATURN_FILTERS):
        raise RuntimeError(f"no Minnaert k and I/F scale for {SATURN_FILTERS} in {source.name}")
    return tuple(rows[name][0] for name in SATURN_FILTERS), tuple(rows[name][1] for name in SATURN_FILTERS)

def fill_zonal(image: np.ndarray) -> np.ndarray:
    rows, cols = image.shape
    kept = np.isfinite(image) & (image > 0)
    hole = ~kept
    reach_y, reach_x = round(rows * 2 / 180), round(cols * 2 / 360)
    for shift in range(1, reach_y + 1):
        hole[shift:] |= ~kept[:-shift]
        hole[:-shift] |= ~kept[shift:]
    grown = hole.copy()
    for shift in range(1, reach_x + 1):
        grown |= np.roll(hole, shift, axis=1) | np.roll(hole, -shift, axis=1)
    kept = ~grown
    count = kept.sum(axis=1)
    good = count >= cols // 2
    if good.sum() < rows // 3:
        raise RuntimeError("the Saturn map is mostly empty")
    mean = np.where(kept, image, 0).sum(axis=1) / np.maximum(count, 1)
    row = np.arange(rows)
    profile = np.interp(row, row[good], mean[good])
    out = np.where(kept & good[:, None], image, profile[:, None])
    return out.astype(np.float32)

def saturn_rings(source: Path, limb_k: tuple) -> Image.Image:
    table = np.loadtxt(source, delimiter=",", usecols=(0, 4, 5))
    radius, tau, ceiling = table[table[:, 1] > -0.5].T
    tau = np.clip(tau, 0.0, None)
    tau = np.where(ceiling > 0, np.minimum(tau, ceiling), tau)
    tau = np.minimum(tau, RING_TAU_MAX)
    km = np.arange(RING_INNER_KM, RING_OUTER_KM + 1.0)
    fine = np.interp(km, radius, tau, left=0.0, right=0.0)
    fine[(km > 136800) & (np.abs(km - 140220) > 300)] = 0.0
    index = np.minimum(((km - RING_INNER_KM) / (RING_OUTER_KM - RING_INNER_KM) * RING_TEXELS).astype(int),
                       RING_TEXELS - 1)
    through = np.bincount(index, np.exp(-fine), RING_TEXELS) / np.bincount(index, minlength=RING_TEXELS)
    texel_tau = np.minimum(-np.log(np.maximum(through, np.exp(-RING_TAU_MAX))), RING_TAU_MAX)
    centre = RING_INNER_KM + (np.arange(RING_TEXELS) + 0.5) / RING_TEXELS * (RING_OUTER_KM - RING_INNER_KM)
    stops = [r for r, _ in RING_ALBEDO]
    albedo = [np.interp(centre, stops, [c[i] for _, c in RING_ALBEDO]) for i in range(3)]
    out = np.zeros((16, RING_TEXELS, 4), np.uint8)
    out[:8] = (np.stack(albedo + [np.sqrt(texel_tau / RING_TAU_MAX)], axis=-1) * 255.0 + 0.5).astype(np.uint8)
    out[8:, :, :3] = (np.clip(limb_k, 0, 1) * 255.0 + 0.5).astype(np.uint8)
    return Image.fromarray(out, "RGBA")

def fetch_saturn(root: Path, cache: Path, size: str) -> None:
    folder = root / size
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / f"{size}_saturn.png"
    rings = folder / f"{size}_saturn_rings.png"
    if path.exists() and rings.exists():
        return
    limb_k, factors = saturn_readme(download(SATURN_README, cache))
    if not rings.exists():
        image = saturn_rings(download(RING_PROFILE, cache), limb_k)
        print(f"writing {rings.name} ...", flush=True)
        save(image, rings)
    if path.exists():
        return
    linear = np.stack([fill_zonal(read_fits_image(download(SATURN.format(name.lower()), cache)) * factor)
                       for name, factor in zip(SATURN_FILTERS, factors)], axis=-1)
    if size == "2k":
        linear = np.stack([np.asarray(Image.fromarray(linear[..., c]).resize((2048, 1024), Image.LANCZOS))
                           for c in range(3)], axis=-1)
    linear = np.clip(linear / SATURN_MAP_MAX, 0.0, 1.0)
    srgb = np.where(linear <= 0.0031308, linear * 12.92, 1.055 * np.power(linear, 1.0 / 2.4) - 0.055)
    out = srgb * 255.0 + (np.random.default_rng(0).random(srgb.shape, np.float32) - 0.5)
    print(f"writing {path.name} ...", flush=True)
    save(Image.fromarray(np.clip(out + 0.5, 0, 255).astype(np.uint8)), path)

def giant_channel(image: np.ndarray, albedo: float, k: float, cut: float = 10.0) -> np.ndarray:
    rows, cols = image.shape
    if rows < cols // 2:
        pad = (cols // 2 - rows) // 2
        image = np.pad(image, ((pad, cols // 2 - rows - pad), (0, 0)))
    rows = image.shape[0]
    out = np.where(np.isfinite(image) & (image > 0), image, np.nan)
    seen = np.nonzero(np.isfinite(out).mean(axis=1) > 0.5)[0]
    if seen.size < rows // 3:
        raise RuntimeError("the ice giant map is mostly empty")
    top, edge = seen[0], round(rows * (90 - cut) / 180)
    step = rows // 36 
    x = np.arange(cols)
    for row in range(top, edge + 1):
        good = np.isfinite(out[row])
        out[row] = np.interp(x, x[good], out[row, good], period=cols)
        zonal = np.median(out[row])
        out[row] = zonal + (out[row] - zonal) * min((edge - row) / (4 * step), 1.0)
    weight = np.cos((0.5 - (np.arange(top, edge + 1) + 0.5) / rows) * np.pi)
    mean = np.average(out[top:edge + 1].mean(axis=1), weights=weight)
    band = out[edge - step:edge + 1].mean()
    for row in range(edge + 1, rows):
        blend = min((row - edge) / step, 1.0)
        out[row] = out[edge] * (1 - blend) + band * blend
    out[:top] = out[top]
    return (out * (albedo * (2 * k + 1) / 2 / mean)).astype(np.float32)

def fetch_uranus(root: Path, cache: Path, size: str) -> None:
    folder = root / size
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / f"{size}_uranus.png"
    if path.exists():
        return
    channels = (giant_channel(read_fits_image(download(URANUS.format(name), cache)), albedo, k)
                for name, albedo, k in URANUS_FILTERS)
    linear = np.stack([np.asarray(Image.fromarray(c).resize((2048, 1024), Image.LANCZOS))
                       for c in channels], axis=-1)
    linear = np.clip(linear / URANUS_MAP_MAX, 0.0, 1.0)
    srgb = np.where(linear <= 0.0031308, linear * 12.92, 1.055 * np.power(linear, 1.0 / 2.4) - 0.055)
    out = srgb * 255.0 + (np.random.default_rng(0).random(srgb.shape, np.float32) - 0.5)
    print(f"writing {path.name} ...", flush=True)
    save(Image.fromarray(np.clip(out + 0.5, 0, 255).astype(np.uint8)), path)

def fetch_neptune(root: Path, cache: Path, size: str) -> None:
    folder = root / size
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / f"{size}_neptune.png"
    if path.exists():
        return
    channels = (giant_channel(read_fits_image(download(NEPTUNE.format(name), cache))[::-1], albedo, k, -35.0)[::-1]
                for name, albedo, k in NEPTUNE_FILTERS)
    linear = np.stack([np.asarray(Image.fromarray(np.ascontiguousarray(c)).resize((2048, 1024), Image.LANCZOS))
                       for c in channels], axis=-1)
    linear = np.clip(linear / NEPTUNE_MAP_MAX, 0.0, 1.0)
    srgb = np.where(linear <= 0.0031308, linear * 12.92, 1.055 * np.power(linear, 1.0 / 2.4) - 0.055)
    out = srgb * 255.0 + (np.random.default_rng(0).random(srgb.shape, np.float32) - 0.5)
    print(f"writing {path.name} ...", flush=True)
    save(Image.fromarray(np.clip(out + 0.5, 0, 255).astype(np.uint8)), path)

def milky_way_linear(cache: Path) -> np.ndarray:
    source = download(MILKY_WAY, cache)
    with OpenEXR.File(str(source)) as exr:
        channels = exr.channels()
        if "RGB" in channels:
            linear = np.array(channels["RGB"].pixels, np.float32)
        else:
            linear = np.stack([channels[c].pixels for c in "RGB"], axis=-1).astype(np.float32)
    linear = np.maximum(np.nan_to_num(linear), 0.0)

    linear *= 0.25 / max(float(np.percentile(linear[::8, ::8], 99.5)), 1e-6)
    return np.minimum(linear, 1.0)

def fetch_sky(root: Path, cache: Path, web: bool = False) -> None:
    extension = "webp" if web else "png"
    path = root / "sky" / f"milkyway.{extension}"
    catalog = root / "sky" / "stars.bin"
    need_image = not path.exists()
    need_stars = not web and not catalog.exists()
    if not need_image and not need_stars:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    linear = milky_way_linear(cache)
    if need_image:
        print(f"converting Milky Way to {extension.upper()} ...", flush=True)
        srgb = np.where(linear <= 0.0031308, linear * 12.92,
                        1.055 * np.power(linear, 1 / 2.4) - 0.055) * 255.0

        srgb += np.random.default_rng(0).random(srgb.shape, np.float32)
        save(Image.fromarray(np.clip(srgb, 0, 255).astype(np.uint8)), path)
    if need_stars:
        stars.build(catalog, download(stars.HIPPARCOS, cache),
                    [download(url, cache) for url in stars.TYCHO],
                    download(stars.TYCHO_SUPPLEMENT, cache), linear)

def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=Path(__file__).parent / "assets")
    parser.add_argument("--sizes", nargs="+", choices=("2k", "8k"), default=["2k"])
    parser.add_argument("--web", action="store_true")
    args = parser.parse_args()
    cache = args.out.resolve().parent / "asset-cache"
    cache.mkdir(parents=True, exist_ok=True)
    try:
        if not args.web:
            kernels.fetch(args.out / "kernels", download)
        fetch_sky(args.out, cache, web=args.web)
        for size in args.sizes:
            fetch(args.out, cache, size)
            if not args.web:
                fetch_sun(args.out, cache, size)
                fetch_mercury(args.out, cache, size)
                fetch_mars(args.out, cache, size)
                fetch_jupiter(args.out, cache, size)
                fetch_saturn(args.out, cache, size)
                fetch_uranus(args.out, cache, size)
                fetch_neptune(args.out, cache, size)
    except OSError as error:
        sys.exit(f"error: {error}")

if __name__ == "__main__":
    main()