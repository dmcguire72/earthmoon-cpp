#!/usr/bin/env python3
import gzip
import struct

import numpy as np

CDS = "https://vizier.cfa.harvard.edu/ftp/cats/I/"
HIPPARCOS = CDS + "239/hip_main.dat"
TYCHO = [CDS + f"259/tyc2.dat.{i:02d}.gz" for i in range(20)]
TYCHO_SUPPLEMENT = CDS + "259/suppl_1.dat.gz"

EPOCH = 2027.0
CELLS_PER_EDGE = 16
SOLAR_BV = 0.65
SUN_V = -26.74
ALL_SKY_S10 = 133.0
SKY_SQUARE_DEGREES = 41252.96
SUN_IRRADIANCE = 2.2 * np.pi

def number(text):
    text = text.strip()
    return float(text) if text else None

def lines(path):
    with open(path, "rb") as probe:
        compressed = probe.read(2) == b"\x1f\x8b"
    with (gzip.open if compressed else open)(path, "rt", encoding="ascii") as stream:
        for line in stream:
            yield line.rstrip("\r\n").split("|")

def moved(ra, dec, pm_ra, pm_dec, years):
    degrees = years / 3.6e6
    cos_dec = max(np.cos(np.radians(dec)), 1e-6)
    return ra + (pm_ra or 0.0) * degrees / cos_dec, dec + (pm_dec or 0.0) * degrees

def sexagesimal(text):
    sign = -1.0 if text.strip().startswith("-") else 1.0
    a, b, c = (abs(float(part)) for part in text.split())
    return sign * (a + b / 60.0 + c / 3600.0)

def hipparcos(path, stars, seen):
    for f in lines(path):
        v = number(f[5])
        if v is None:
            continue
        ra, dec = number(f[8]), number(f[9])
        if ra is None or dec is None:
            ra, dec = 15.0 * sexagesimal(f[3]), sexagesimal(f[4])
        ra, dec = moved(ra, dec, number(f[12]), number(f[13]), EPOCH - 1991.25)
        bv = number(f[37])
        seen.add(int(f[1]))
        stars.append((ra, dec, v, SOLAR_BV if bv is None else bv))

def johnson(bt, vt):
    if bt is None or vt is None:
        return (vt if bt is None else bt), SOLAR_BV
    return vt - 0.090 * (bt - vt), 0.850 * (bt - vt)

def is_listed(field, seen):
    hip = field[:6].strip()
    return bool(hip) and int(hip) in seen

def tycho(path, stars, seen):
    for f in lines(path):
        if is_listed(f[23], seen):
            continue
        bt, vt = number(f[17]), number(f[19])
        if bt is None and vt is None:
            continue
        ra, dec = number(f[2]), number(f[3])
        if ra is None or dec is None:
            ra, dec = number(f[24]), number(f[25])
        else:
            ra, dec = moved(ra, dec, number(f[4]), number(f[5]), EPOCH - 2000.0)
        stars.append((ra, dec, *johnson(bt, vt)))

def tycho_supplement(path, stars, seen):
    for f in lines(path):
        if is_listed(f[17], seen):
            continue
        bt, vt = number(f[11]), number(f[13])
        if bt is None and vt is None:
            continue
        ra, dec = moved(number(f[2]), number(f[3]), number(f[4]), number(f[5]), EPOCH - 1991.25)
        stars.append((ra, dec, *johnson(bt, vt)))

def blackbody_rgb(kelvin):
    nm = np.arange(380.0, 781.0, 5.0)

    def lobe(mu, below, above):
        return np.exp(-0.5 * ((nm - mu) / np.where(nm < mu, below, above)) ** 2)

    x = 1.056 * lobe(599.8, 37.9, 31.0) + 0.362 * lobe(442.0, 16.0, 26.7) - 0.065 * lobe(501.1, 20.4, 26.2)
    y = 0.821 * lobe(568.8, 46.9, 40.5) + 0.286 * lobe(530.9, 16.3, 31.1)
    z = 1.217 * lobe(437.0, 11.8, 36.0) + 0.681 * lobe(459.0, 26.0, 13.8)
    planck = 1.0 / (nm ** 5 * np.expm1(1.4388e7 / (nm * kelvin)))
    xyz = np.array([(planck * c).sum() for c in (x, y, z)])
    to_rgb = np.array([[3.2406, -1.5372, -0.4986], [-0.9689, 1.8758, 0.0415], [0.0557, -0.2040, 1.0570]])
    return np.maximum(to_rgb @ (xyz / xyz[1]), 0.0)

def temperature(bv):
    return 4600.0 * (1.0 / (0.92 * bv + 1.7) + 1.0 / (0.92 * bv + 0.62))

def colours(bv):
    table_bv = np.linspace(-0.4, 2.0, 241)
    sun = blackbody_rgb(temperature(SOLAR_BV))
    table = np.array([blackbody_rgb(temperature(b)) / sun for b in table_bv])
    table /= table.max(axis=1, keepdims=True)
    index = np.clip(np.round((bv + 0.4) * 100.0), 0, 240).astype(np.int64)
    rgba = np.full((len(bv), 4), 255, np.uint8)
    rgba[:, :3] = (table[index] * 255.0 + 0.5).astype(np.uint8)
    return rgba

def world_directions(ra, dec):
    ra, dec = np.radians(ra), np.radians(dec)
    x, y, z = np.cos(dec) * np.cos(ra), np.cos(dec) * np.sin(ra), np.sin(dec)
    return np.stack([y, z, -x], axis=1)

def face_direction(face, s, t):
    a, b = np.tan(s * np.pi / 4), np.tan(t * np.pi / 4)
    sign = 1.0 if face % 2 == 0 else -1.0
    d = np.array([[sign, b, a], [a, sign, b], [a, b, sign]][face // 2])
    return d / np.linalg.norm(d)

def cell_indices(d):
    axis = np.argmax(np.abs(d), axis=1)
    rows = np.arange(len(d))
    major = d[rows, axis]
    face = axis * 2 + (major < 0)
    u = np.where(axis == 0, d[:, 2], d[:, 0]) / np.abs(major)
    v = np.where(axis == 1, d[:, 2], d[:, 1]) / np.abs(major)

    def step(w):
        return np.clip(((np.arctan(w) * 4 / np.pi + 1) / 2 * CELLS_PER_EDGE).astype(np.int64),
                       0, CELLS_PER_EDGE - 1)

    return (face * CELLS_PER_EDGE + step(v)) * CELLS_PER_EDGE + step(u)

def cell_bounds():
    edges = np.linspace(-1, 1, CELLS_PER_EDGE + 1)
    for face in range(6):
        for j in range(CELLS_PER_EDGE):
            for i in range(CELLS_PER_EDGE):
                corners = [face_direction(face, edges[i + a], edges[j + b]) for a in (0, 1) for b in (0, 1)]
                centre = np.sum(corners, axis=0)
                centre /= np.linalg.norm(centre)
                radius = max(np.arccos(np.clip(np.dot(centre, c), -1, 1)) for c in corners)
                yield centre, radius

def milky_way_radiance(milky_way, magnitudes):
    rows, cols = milky_way.shape[:2]
    latitude = (0.5 - (np.arange(rows) + 0.5) / rows) * np.pi
    solid_angle = np.cos(latitude) * (np.pi / rows) * (2 * np.pi / cols)
    luminance = milky_way @ np.array([0.2126, 0.7152, 0.0722], np.float32)
    integral = float(np.dot(luminance.sum(axis=1, dtype=np.float64), solid_angle))

    total = ALL_SKY_S10 * SKY_SQUARE_DEGREES * 10.0 ** -4.0
    catalog = float(np.sum(10.0 ** (-0.4 * magnitudes)))
    remainder = max(total - catalog, 0.2 * total)
    print(f"starlight: {total:.0f} mag-0 stars in all, {catalog:.0f} in the catalogs, "
          f"{remainder:.0f} left for the Milky Way image")
    return SUN_IRRADIANCE * 10.0 ** (0.4 * SUN_V) * remainder / integral

def build(path, hip_file, tycho_files, supplement_file, milky_way):
    stars, seen = [], set()
    print("reading Hipparcos ...", flush=True)
    hipparcos(hip_file, stars, seen)
    print("reading Tycho-2 ...", flush=True)
    for file in tycho_files:
        tycho(file, stars, seen)
    tycho_supplement(supplement_file, stars, seen)

    ra, dec, v, bv = np.array(stars, np.float64).T
    directions = world_directions(ra, dec)
    cells = cell_indices(directions)
    order = np.lexsort((v, cells))
    counts = np.bincount(cells, minlength=6 * CELLS_PER_EDGE ** 2)
    firsts = np.concatenate(([0], np.cumsum(counts)[:-1]))

    records = np.zeros(len(v), dtype=[("direction", "<f4", 3), ("magnitude", "<f4"), ("rgba", "u1", 4)])
    records["direction"] = directions[order]
    records["magnitude"] = v[order]
    records["rgba"] = colours(bv[order])

    partial = path.with_name(path.name + ".partial")
    with open(partial, "wb") as out:
        out.write(struct.pack("<4sIIIf", b"STAR", 1, len(v), len(counts), milky_way_radiance(milky_way, v)))
        for (centre, radius), first, count in zip(cell_bounds(), firsts, counts):
            out.write(struct.pack("<4f2I", *centre, radius, first, count))
        out.write(records.tobytes())
    partial.replace(path)
    print(f"writing {path.name}: {len(v)} stars", flush=True)
