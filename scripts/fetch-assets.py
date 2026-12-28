#!/usr/bin/env python3
import argparse
import json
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
    except OSError as error:
        sys.exit(f"error: {error}")


if __name__ == "__main__":
    main()