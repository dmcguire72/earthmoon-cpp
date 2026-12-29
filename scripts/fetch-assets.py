#!/usr/bin/env python3
import argparse
import datetime
import json
import re
import shutil
import sys
import urllib.request
from pathlib import Path
from urllib.parse import quote

try:
    import numpy as np
    import OpenEXR
    from PIL import Image
except ImportError:
    sys.exit(f'error: run "{sys.executable}" -m pip install numpy pillow OpenEXR')

Image.MAX_IMAGE_PIXELS = None

EO = "https://assets.science.nasa.gov/content/dam/science/esd/eo/images/"
SVS = "https://svs.gsfc.nasa.gov/vis/a000000/"
DAY = EO + "bmng/bmng-topography/december/world.topo.200412.3x{}.jpg"
NIGHT = EO + "imagerecords/144000/144898/BlackMarble_2016_3km.jpg"
CLOUD_ITEM = "VE-IMG-2432"
ELEVATION = EO + "bmng/topography/gebco_08_rev_elev_21600x10800.jpg"
MOON_COLOR = SVS + "a004700/a004720/lroc_color_poles_{}.tif"
MOON_HEIGHT = "https://imbrium.mit.edu/DATA/LOLA_GDR/CYLINDRICAL/IMG/LDEM_16.IMG"
MOON_DEM_SHAPE = (2880, 5760)
MILKY_WAY = SVS + "a004800/a004851/milkyway_2020_8k_gal.exr"

SDO = "https://sdo.gsfc.nasa.gov/assets/img/browse/"
SUN_DATES = [datetime.date(2024, 5, day) for day in (3, 9, 16, 23)]
PROMINENCE_HEIGHT = 0.25

def download(url: str, cache: Path) -> Path:
    path = cache / url.rsplit("/", 1)[1]
    if path.exists():
        return path
    print(f"downloading {path.name} ...", flush=True)
    partial = path.with_name(path.name + ".download")
    request = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
    try:
        with urllib.request.urlopen(request, timeout=120) as response, open(partial, "wb") as out:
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
        with urllib.request.urlopen(request, timeout=120) as response:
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

def height(source: Path, size: tuple) -> np.ndarray:
    with Image.open(source) as image:
        return np.asarray(image.convert("F").resize(size, Image.BILINEAR), np.float32)

def moon_height(source: Path, size: tuple) -> np.ndarray:
    rows, cols = MOON_DEM_SHAPE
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
    out = np.asarray(Image.fromarray(raw).resize(size, Image.BILINEAR), np.float32)
    if float(out.max() - out.min()) == 0.0:
        raise RuntimeError(
            f"moon heightmap collapsed during resize: raw={raw.min()}..{raw.max()}"
        )
    return out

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

    def day():
        return resized(download(DAY.format("21600x10800" if big else "5400x2700"), cache),
                       dims, "RGB")

    def elevation():
        metres = height(download(ELEVATION, cache), dims) * (6400.0 / 255.0)
        metres[metres < 60.0] = 0.0
        return metres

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
    build("moon", lambda: resized(
        download(MOON_COLOR.format("8k" if big else "2k"), cache), dims, "RGB"))
    build("moon_normal", lambda: normal_map(
        moon_height(download(MOON_HEIGHT, cache), dims) * 0.5,
        1737400.0, 3.0 if big else 4.0))

def fetch_sky(root: Path, cache: Path, web: bool = False) -> None:
    extension = "webp" if web else "png"
    path = root / "sky" / f"milkyway.{extension}"
    if path.exists():
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    source = download(MILKY_WAY, cache)
    print(f"converting Milky Way to {extension.upper()} ...", flush=True)
    with OpenEXR.File(str(source)) as exr:
        channels = exr.channels()
        if "RGB" in channels:
            linear = np.array(channels["RGB"].pixels, np.float32)
        else:
            linear = np.stack([channels[c].pixels for c in "RGB"], axis=-1).astype(np.float32)
    linear = np.maximum(np.nan_to_num(linear), 0.0)

    linear *= 0.25 / max(float(np.percentile(linear[::8, ::8], 99.5)), 1e-6)
    linear = np.minimum(linear, 1.0)
    srgb = np.where(linear <= 0.0031308, linear * 12.92,
                    1.055 * np.power(linear, 1 / 2.4) - 0.055) * 255.0

    srgb += np.random.default_rng(0).random(srgb.shape, np.float32)
    save(Image.fromarray(np.clip(srgb, 0, 255).astype(np.uint8)), path)

def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=Path(__file__).parent / "assets")
    parser.add_argument("--sizes", nargs="+", choices=("2k", "8k"), default=["2k"])
    parser.add_argument("--web", action="store_true")
    args = parser.parse_args()
    cache = args.out.resolve().parent / "asset-cache"
    cache.mkdir(parents=True, exist_ok=True)
    try:
        fetch_sky(args.out, cache, web=args.web)
        for size in args.sizes:
            fetch(args.out, cache, size)
            if not args.web:  # the web build has no Sun yet
                fetch_sun(args.out, cache, size)
    except OSError as error:
        sys.exit(f"error: {error}")


if __name__ == "__main__":
    main()