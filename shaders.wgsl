struct Constants {
    time: f32,
    width: f32,
    height: f32,
    exposure: f32,
    hdrPeakRatio: f32,
    scRgbScale: f32,
    isHdr: f32,
    encodeSrgb: f32,
    lutSliceW: f32,
    deltaTime: f32,
    resetAurora: f32,
    lutPad: f32,
}

@group(0) @binding(0) var<uniform> C: Constants;
@group(0) @binding(1) var samp: sampler;
@group(0) @binding(2) var earthMap: texture_2d<f32>;
@group(0) @binding(3) var moonMap: texture_2d<f32>;
@group(0) @binding(4) var nightMap: texture_2d<f32>;
@group(0) @binding(5) var specMap: texture_2d<f32>;
@group(0) @binding(6) var cloudMap: texture_2d<f32>;
@group(0) @binding(7) var normalMap: texture_2d<f32>;
@group(0) @binding(8) var moonNormalMap: texture_2d<f32>;
@group(0) @binding(9) var skyMap: texture_2d<f32>;
@group(0) @binding(10) var texA: texture_2d<f32>;
@group(0) @binding(11) var texB: texture_2d<f32>;

@group(0) @binding(12) var lutSampler: sampler;
@group(0) @binding(13) var sunOpticalDepthLut: texture_3d<f32>;
@group(0) @binding(14) var auroraMap: texture_2d<f32>;
@group(0) @binding(15) var auroraPrevMap: texture_2d<f32>;

override X_SCALE: f32 = 1.125; // 2 * height / width

const PI = 3.14159265;
const SLICES = 96u;
const STACKS = 48u;

const BUMPINESS = 1.35;

const WORLD_TO_KM = 4900.769;
const ATMOS_THICKNESS = 1.0;   // 1 = physical, ~127 km shell
const RAYLEIGH_SCALE_HEIGHT = 0.0016324 * ATMOS_THICKNESS; // 8.0 km
const MIE_SCALE_HEIGHT = 0.00024486 * ATMOS_THICKNESS;     // 1.2 km

const PLANET_CENTER = vec3f(0.0, 0.0, 5.0);
const SUN_DIR = vec3f(-0.96225045, 0.19245009, -0.19245009);

const BETA_R = vec3f(25.09, 59.46, 148.62);
const BETA_M_SCA = 19.59;
const BETA_M_EXT = 20.62;
const BETA_O = vec3f(3.19, 9.22, 0.417);

const EARTH_FLATTENING = 1.0 / 298.257223563;
const EARTH_EQ_RADIUS = 6378.137 / WORLD_TO_KM;
const EARTH_POLAR_RADIUS = EARTH_EQ_RADIUS * (1.0 - EARTH_FLATTENING);
const EARTH_E2 = EARTH_FLATTENING * (2.0 - EARTH_FLATTENING);
const ATMOS_HEIGHT = 0.026 * ATMOS_THICKNESS;
const GROUND_RADII = vec3f(EARTH_EQ_RADIUS, EARTH_POLAR_RADIUS, EARTH_EQ_RADIUS);
const ATMOS_RADII = vec3f(EARTH_EQ_RADIUS + ATMOS_HEIGHT, EARTH_POLAR_RADIUS + ATMOS_HEIGHT,
                          EARTH_EQ_RADIUS + ATMOS_HEIGHT);

const SUN_LUT_SIZE = vec3f(512.0, 128.0, 8.0);
const LUT_RC_MIN = (EARTH_POLAR_RADIUS * EARTH_POLAR_RADIUS) / EARTH_EQ_RADIUS;
const LUT_RC_MAX = (EARTH_EQ_RADIUS * EARTH_EQ_RADIUS) / EARTH_POLAR_RADIUS;

const GM_NORTH_BODY = vec3f(-0.151876, 0.987275, -0.047130);
const AURORA_ALT_SCALE = 1.0;
const AURORA_MIN_KM = 82.0;
const AURORA_MAX_KM = 275.0;
const AURORA_REF_KM = 110.0;
const AURORA_MIN_ALT = (AURORA_MIN_KM * AURORA_ALT_SCALE) / WORLD_TO_KM;
const AURORA_MAX_ALT = (AURORA_MAX_KM * AURORA_ALT_SCALE) / WORLD_TO_KM;
const AURORA_REF_R = EARTH_EQ_RADIUS + (AURORA_REF_KM * AURORA_ALT_SCALE) / WORLD_TO_KM;
const AURORA_MIN_RADII = vec3f(EARTH_EQ_RADIUS + AURORA_MIN_ALT, EARTH_POLAR_RADIUS + AURORA_MIN_ALT,
                               EARTH_EQ_RADIUS + AURORA_MIN_ALT);
const AURORA_MAX_RADII = vec3f(EARTH_EQ_RADIUS + AURORA_MAX_ALT, EARTH_POLAR_RADIUS + AURORA_MAX_ALT,
                               EARTH_EQ_RADIUS + AURORA_MAX_ALT);
const AURORA_MAX_COLAT = 55.0 * PI / 180.0;

const AURORA_COL_5577 = vec3f(0.288, 1.000, 0.000);
const AURORA_COL_6300 = vec3f(1.000, 0.000, 0.060);
const AURORA_COL_N2_BORDER = vec3f(0.580, 0.030, 0.720);
const AURORA_COL_SUNLIT = vec3f(0.180, 0.050, 1.000);

const SKY_BRIGHTNESS = 1.0;
// how strong the atmosphere colors things behind it: 0 = dims, 1 = physical.
const LIMB_TINT = 0.15;
// How many stops of extra exposure the Milky Way needs.
const SKY_STOPS = 8.0;
const SKY_YAW = 0.45;    // puts the galactic core left of Earth
const SKY_PITCH = 0.0;
const SKY_ROLL = -0.35;

const BLOOM_THRESHOLD = 1.1;
const BLOOM_KNEE = 0.7;
const BLOOM_INTENSITY = 0.31;

const FLARE_GHOST_INTENSITY = 0.032;
const FLARE_HALO_INTENSITY = 0.009;
const FLARE_DISPERSAL = 0.20;
const FLARE_HALO_WIDTH = 0.30;

fn roll(v: vec3f, a: f32) -> vec3f {
    let s = sin(a);
    let c = cos(a);
    return vec3f(c * v.x - s * v.y, s * v.x + c * v.y, v.z);
}

fn view(v: vec3f) -> vec3f {
    let s = sin(0.3);
    let c = cos(0.3);
    return vec3f(v.x, c * v.y + s * v.z, c * v.z - s * v.y);
}

fn invView(v: vec3f) -> vec3f {
    let s = sin(0.3);
    let c = cos(0.3);
    return vec3f(v.x, c * v.y - s * v.z, c * v.z + s * v.y);
}

fn fromEarthLocal(v: vec3f) -> vec3f { return view(roll(v, -0.41)); }
fn toEarthLocal(v: vec3f) -> vec3f { return roll(invView(v), 0.41); }

fn geodeticSurfacePoint(lat: f32, lon: f32) -> vec3f {
    let sinLat = sin(lat);
    let cosLat = cos(lat);
    let primeVertical = EARTH_EQ_RADIUS / sqrt(max(1.0 - EARTH_E2 * sinLat * sinLat, 1e-6));
    let cyl = primeVertical * cosLat;
    return vec3f(cyl * sin(lon), primeVertical * (1.0 - EARTH_E2) * sinLat, -cyl * cos(lon));
}

struct SurfaceFrame {
    pSurf: vec3f,
    nSurf: vec3f,
    altitude: f32,
}

fn ellipsoidSurfaceFrame(pLocal: vec3f) -> SurfaceFrame {
    let q = length(pLocal / GROUND_RADII);
    if (q < 1e-6) {
        return SurfaceFrame(vec3f(0.0, EARTH_POLAR_RADIUS, 0.0), vec3f(0.0, 1.0, 0.0),
                            -EARTH_POLAR_RADIUS);
    }

    let r2 = GROUND_RADII * GROUND_RADII;
    let invR2 = 1.0 / r2;
    let p0 = pLocal / q;
    let grad0 = p0 * invR2;
    let n0 = normalize(grad0);
    var lambda = dot(pLocal - p0, n0) / length(grad0);

    const minLambda = -0.5 * EARTH_POLAR_RADIUS * EARTH_POLAR_RADIUS;
    for (var iter = 0; iter < 2; iter++) {
        lambda = max(lambda, minLambda);
        let denom = r2 + lambda;
        let s = (pLocal * GROUND_RADII) / denom;
        let g = dot(s, s) - 1.0;
        let dg = -2.0 * dot(s * s, 1.0 / denom);
        lambda -= g / min(dg, -1e-12);
    }

    lambda = max(lambda, minLambda);
    let pSurf = (pLocal * r2) / (r2 + lambda);
    let nSurf = normalize(pSurf * invR2);
    return SurfaceFrame(pSurf, nSurf, dot(pLocal - pSurf, nSurf));
}

fn ellipsoidAltitude(pLocal: vec3f) -> f32 {
    return ellipsoidSurfaceFrame(pLocal).altitude;
}

fn ellipsoidCurvatureRadius(pSurf: vec3f, nSurf: vec3f, dLocal: vec3f) -> f32 {
    let tang = dLocal - nSurf * dot(nSurf, dLocal);
    let tangLen = length(tang);
    if (tangLen <= 1e-5) { return EARTH_EQ_RADIUS; }
    let tDir = tang / tangLen;
    let invR2 = 1.0 / (GROUND_RADII * GROUND_RADII);
    return clamp(length(pSurf * invR2) / max(dot(tDir, tDir * invR2), 1e-12),
                 LUT_RC_MIN, LUT_RC_MAX);
}

struct V {
    @builtin(position) pos: vec4f,
    @location(0) normal: vec3f,
    @location(1) uv: vec2f,
    @location(2) @interpolate(flat) body: u32,   // 0 = Earth, 1 = Moon, 2 = atmosphere
    @location(3) worldPos: vec3f,
}

@vertex
fn vs(@builtin(vertex_index) id: u32) -> V {
    var corner = array<vec2f, 6>(
        vec2f(0, 0), vec2f(1, 0), vec2f(0, 1),
        vec2f(1, 0), vec2f(1, 1), vec2f(0, 1));

    let perSphere = SLICES * STACKS * 6u;
    let body = id / perSphere;
    let tile = (id % perSphere) / 6u;

    let uv = (vec2f(f32(tile % SLICES), f32(tile / SLICES)) + corner[id % 6u]) /
             vec2f(f32(SLICES), f32(STACKS));
    var lon = (uv.x - 0.5) * 2.0 * PI;
    let lat = (0.5 - uv.y) * PI;

    let orbit = C.time * 0.12 + 1.0;
    lon += select(C.time * 0.3, orbit + PI, body == 1u);

    var n = vec3f(cos(lat) * sin(lon), sin(lat), -cos(lat) * cos(lon));
    var world: vec3f;
    if (body == 0u) {
        world = fromEarthLocal(geodeticSurfacePoint(lat, lon));
        n = fromEarthLocal(n);
    } else if (body == 2u) {
        world = fromEarthLocal(n * (max(ATMOS_RADII, AURORA_MAX_RADII) + 0.002));
        n = fromEarthLocal(n);
    } else {
        world = view(n * 0.35 + vec3f(sin(orbit), 0.0, -cos(orbit)) * 2.6);
        n = view(n);
    }

    world.z += 5.0;

    var o: V;
    o.pos = vec4f(world.x * X_SCALE, world.y * 2.0, (world.z - 1.0) * 20.0 / 19.0, world.z);
    o.normal = n;
    o.uv = uv;
    o.worldPos = world;
    o.body = body;
    return o;
}

struct SkyV {
    @builtin(position) pos: vec4f,
    @location(0) uv: vec2f,
}

@vertex
fn skyVs(@builtin(vertex_index) id: u32) -> SkyV {
    let p = vec2f(f32((id << 1u) & 2u), f32(id & 2u));
    var o: SkyV;
    o.pos = vec4f(p * vec2f(2, -2) + vec2f(-1, 1), 0.999, 1.0);
    o.uv = p;
    return o;
}

fn hash21(q: vec2f) -> f32 {
    var p = fract(q * vec2f(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

fn hash22(p: vec2f) -> vec2f {
    return vec2f(hash21(p + vec2f(17.1, 9.2)), hash21(p + vec2f(43.7, 31.8)));
}

fn milkyWay(uv: vec2f) -> vec3f {
    var d = normalize(vec3f((uv.x - 0.5) * C.width / C.height, 0.5 - uv.y, 1.0));
    var s = sin(SKY_ROLL);
    var c = cos(SKY_ROLL);
    d = vec3f(c * d.x - s * d.y, s * d.x + c * d.y, d.z);
    s = sin(SKY_PITCH);
    c = cos(SKY_PITCH);
    d = vec3f(d.x, c * d.y + s * d.z, c * d.z - s * d.y);
    s = sin(SKY_YAW);
    c = cos(SKY_YAW);
    d = vec3f(c * d.x + s * d.z, d.y, c * d.z - s * d.x);

    let skyUv = vec2f(0.5 - atan2(d.x, d.z) / (2.0 * PI),
                      acos(clamp(d.y, -1.0, 1.0)) / PI);

    let color = textureSampleLevel(skyMap, samp, skyUv, 0.0).rgb;
    return color * SKY_BRIGHTNESS * exp2(-SKY_STOPS);
}

@fragment
fn skyPs(i: SkyV) -> @location(0) vec4f {
    let pixel = i.uv * vec2f(C.width, C.height);

    let cellA = floor(pixel / 8.0);
    let localA = fract(pixel / 8.0);
    let seedA = hash21(cellA);
    let centerA = 0.12 + hash22(cellA + 3.7) * 0.76;
    let distanceA = length((localA - centerA) * 8.0);
    let radiusA = mix(0.48, 1.12, hash21(cellA + 71.3));
    let chanceA = smoothstep(0.93, 0.995, seedA);
    let coreA = 1.0 - smoothstep(radiusA * 0.42, radiusA + 0.55, distanceA);
    let twinkleA = 0.86 + 0.14 * sin(C.time * (0.7 + seedA * 1.8) + seedA * 6.2831);
    let tintA = mix(vec3f(0.70, 0.80, 1.0), vec3f(1.0, 0.91, 0.77), hash21(cellA + 19.4));
    var stars = tintA * coreA * chanceA * twinkleA * mix(0.005, 0.08, pow(hash21(cellA + 28.1), 3.0));

    let cellB = floor(pixel / 25.0);
    let localB = fract(pixel / 25.0);
    let seedB = hash21(cellB + 101.7);
    let centerB = 0.14 + hash22(cellB + 81.2) * 0.72;
    let distanceB = length((localB - centerB) * 25.0);
    let radiusB = mix(1.0, 1.8, hash21(cellB + 56.8));
    let chanceB = smoothstep(0.982, 0.999, seedB);
    let coreB = 1.0 - smoothstep(radiusB * 0.35, radiusB + 0.8, distanceB);
    let tintB = mix(vec3f(0.72, 0.84, 1.0), vec3f(1.0, 0.88, 0.70), hash21(cellB + 33.9));

    stars += tintB * coreB * chanceB * mix(0.02, 1.5, pow(hash21(cellB + 12.3), 4.0));

    return vec4f(milkyWay(i.uv) + stars, 1.0);
}

struct Hit {
    hit: bool,
    nearT: f32,
    farT: f32,
}

fn rayEllipsoid(origin: vec3f, direction: vec3f, radii: vec3f) -> Hit {
    let os = toEarthLocal(origin - PLANET_CENTER) / radii;
    let ds = toEarthLocal(direction) / radii;
    let a = dot(ds, ds);
    let b = dot(os, ds);
    let c = dot(os, os) - 1.0;
    let h = b * b - a * c;
    if (h < 0.0) { return Hit(false, 0.0, 0.0); }
    let root = sqrt(h);
    let farT = (-b + root) / a;
    return Hit(farT > 0.0, (-b - root) / a, farT);
}

fn rayleighDensity(altitude: f32) -> f32 {
    return exp(-max(altitude, 0.0) / RAYLEIGH_SCALE_HEIGHT);
}

fn mieDensity(altitude: f32) -> f32 {
    return exp(-max(altitude, 0.0) / MIE_SCALE_HEIGHT);
}

fn ozoneDensity(altitude: f32) -> f32 {
    let altitudeKm = max(altitude, 0.0) * WORLD_TO_KM / ATMOS_THICKNESS;
    return saturate(1.0 - abs(altitudeKm - 25.0) / 15.0);
}

fn clusteredDistance(u: f32, startT: f32, endT: f32, peakT: f32) -> f32 {
    let span = max(endT - startT, 0.000001);
    let split = saturate((peakT - startT) / span);
    if (u < split) {
        let v = u / max(split, 0.0001);
        return startT + (peakT - startT) * (1.0 - (1.0 - v) * (1.0 - v));
    }
    let v = (u - split) / max(1.0 - split, 0.0001);
    return peakT + (endT - peakT) * v * v;
}

@fragment
fn sunLutPs(i: SkyV) -> @location(0) vec4f {
    let rc = mix(LUT_RC_MIN, LUT_RC_MAX, saturate(C.lutSliceW));
    let rTop = rc + ATMOS_HEIGHT;
    let lutH = sqrt((rTop - rc) * (rTop + rc));

    let uv = (i.uv * SUN_LUT_SIZE.xy - 0.5) / (SUN_LUT_SIZE.xy - 1.0);
    let u = saturate(uv.x);
    let v = saturate(uv.y);

    let rho = lutH * v;
    let r = sqrt(rho * rho + rc * rc);
    let d = mix(rTop - r, rho + lutH, u);

    var mu = 1.0;
    if (d >= 1e-6) {
        mu = clamp((lutH * lutH - rho * rho - d * d) / (2.0 * r * d), -1.0, 1.0);
    }

    let pos = vec3f(0.0, r, 0.0);
    let dir = vec3f(sqrt(max(1.0 - mu * mu, 0.0)), mu, 0.0);

    const BAKE_STEPS = 128;
    var optical = vec3f(0.0);
    let closestT = clamp(-r * mu, 0.0, d);

    for (var j = 0; j < BAKE_STEPS; j++) {
        let u0 = f32(j) / f32(BAKE_STEPS);
        let u1 = f32(j + 1) / f32(BAKE_STEPS);
        let t0 = clusteredDistance(u0, 0.0, d, closestT);
        let t1 = clusteredDistance(u1, 0.0, d, closestT);
        let t = clusteredDistance((u0 + u1) * 0.5, 0.0, d, closestT);
        let sampleStep = max(t1 - t0, 0.0);
        let len = length(pos + dir * t);
        let alt = (rho * rho + t * (t + 2.0 * r * mu)) / max(len + rc, 1e-6);
        optical += vec3f(rayleighDensity(alt), mieDensity(alt), ozoneDensity(alt)) * sampleStep;
    }

    return vec4f(optical / ATMOS_THICKNESS, 1.0);
}

fn sunOpticalDepth(samplePosition: vec3f, sunDir: vec3f) -> vec3f {
    let ground = rayEllipsoid(samplePosition, sunDir, GROUND_RADII);
    if (ground.hit && ground.farT > 0.0001 && ground.nearT > -0.0001) {
        return vec3f(1.0e4);
    }

    let pLocal = toEarthLocal(samplePosition - PLANET_CENTER);
    let frame = ellipsoidSurfaceFrame(pLocal);
    if (frame.altitude >= ATMOS_HEIGHT) { return vec3f(0.0); }

    let dLocal = normalize(toEarthLocal(sunDir));
    let mu = clamp(dot(frame.nSurf, dLocal), -1.0, 1.0);
    let h0 = max(frame.altitude, 0.0);

    var rc: f32;
    var muEff = mu;
    if (mu < 0.0) {
        let pS = pLocal / GROUND_RADII;
        let dS = dLocal / GROUND_RADII;
        let tClosest = max(-dot(pS, dS) / max(dot(dS, dS), 1e-12), 0.0);
        let closest = ellipsoidSurfaceFrame(pLocal + dLocal * tClosest);
        let hMin = clamp(closest.altitude, 0.0, h0);

        rc = ellipsoidCurvatureRadius(closest.pSurf, closest.nSurf, dLocal);
        muEff = -sqrt(max((h0 - hMin) * (2.0 * rc + h0 + hMin), 0.0)) / max(rc + h0, 1e-6);
    } else {
        rc = ellipsoidCurvatureRadius(frame.pSurf, frame.nSurf, dLocal);
    }

    let rTop = rc + ATMOS_HEIGHT;
    let lutH = sqrt((rTop - rc) * (rTop + rc));
    let r = rc + h0;
    let rho = sqrt(max(h0 * (2.0 * rc + h0), 0.0));
    let v = saturate(rho / lutH);

    let topDiff = max((rTop - r) * (rTop + r), 0.0);
    let disc = r * r * muEff * muEff + topDiff;
    var d: f32;
    if (muEff >= 0.0) {
        d = topDiff / max(r * muEff + sqrt(disc), 1e-6);
    } else {
        d = max(-r * muEff + sqrt(disc), 0.0);
    }

    let dMin = rTop - r;
    let dMax = rho + lutH;
    let u = saturate((d - dMin) / max(dMax - dMin, 1e-6));
    let w = saturate((rc - LUT_RC_MIN) / (LUT_RC_MAX - LUT_RC_MIN));

    let texUv = (vec3f(u, v, w) * (SUN_LUT_SIZE - 1.0) + 0.5) / SUN_LUT_SIZE;
    return textureSampleLevel(sunOpticalDepthLut, lutSampler, texUv, 0.0).rgb;
}

fn rayleighPhase(cosine: f32) -> f32 {
    return 0.0596831 * (1.0 + cosine * cosine); // 3 / (16 PI)
}

fn miePhase(cosine: f32) -> f32 {
    const g = 0.8;
    const g2 = g * g;
    let denominator = max(1.0 + g2 - 2.0 * g * cosine, 0.001);
    return 0.1193662 * ((1.0 - g2) / (2.0 + g2)) *
           (1.0 + cosine * cosine) / pow(denominator, 1.5);
}

struct GeoFrame {
    m: vec3f,
    noon: vec3f,
    dusk: vec3f,
}

fn geomagneticFrame(sunDir: vec3f) -> GeoFrame {
    let s = sin(C.time * 0.3);
    let c = cos(C.time * 0.3);
    let m = normalize(vec3f(
        GM_NORTH_BODY.x * c - GM_NORTH_BODY.z * s,
        GM_NORTH_BODY.y,
        GM_NORTH_BODY.z * c + GM_NORTH_BODY.x * s));
    let sunLocal = normalize(toEarthLocal(sunDir));
    let eqSun = sunLocal - m * dot(sunLocal, m);
    let eqLen = length(eqSun);
    var noon: vec3f;
    if (eqLen > 1e-5) {
        noon = eqSun / eqLen;
    } else {
        noon = normalize(cross(m, vec3f(0.0, 0.0, 1.0)));
    }
    return GeoFrame(m, noon, normalize(cross(noon, m)));
}

// x * x, as wqsl leaves pow() of a negative base undefined
fn sq(x: f32) -> f32 { return x * x; }

fn aurValueNoise(p: vec2f) -> f32 {
    let i = floor(p);
    let f = fract(p);
    let u = f * f * (3.0 - 2.0 * f);
    let a = hash21(i);
    let b = hash21(i + vec2f(1.0, 0.0));
    let c = hash21(i + vec2f(0.0, 1.0));
    let d = hash21(i + vec2f(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

fn aurFbm(q: vec2f) -> f32 {
    var p = q;
    var sum = 0.0;
    var amp = 0.5;
    const rot = mat2x2f(0.80, -0.60, 0.60, 0.80);  // as p * rot
    for (var i = 0; i < 4; i++) {
        sum += amp * aurValueNoise(p);
        p = (p * rot) * 2.05 + vec2f(13.7, 29.3);
        amp *= 0.5;
    }
    return sum;
}

fn aurCurl(p: vec2f) -> vec2f {
    const eps = 0.06;
    let n1 = aurFbm(p + vec2f(0.0, eps));
    let n2 = aurFbm(p - vec2f(0.0, eps));
    let n3 = aurFbm(p + vec2f(eps, 0.0));
    let n4 = aurFbm(p - vec2f(eps, 0.0));
    return vec2f((n1 - n2) / (2.0 * eps), -(n3 - n4) / (2.0 * eps));
}

fn prevAurora(uv: vec2f) -> vec4f {
    return textureSampleLevel(auroraPrevMap, lutSampler, uv, 0.0);
}

@fragment
fn auroraFootprintPs(i: SkyV) -> @location(0) vec4f {
    let hemi = select(0.0, 1.0, i.uv.x >= 0.5);
    let localU = (i.uv.x - hemi * 0.5) * 2.0;
    let disk = vec2f(localU * 2.0 - 1.0, i.uv.y * 2.0 - 1.0);
    let r = length(disk);
    if (r >= 0.96) { return vec4f(0.0); }

    let colat = r * AURORA_MAX_COLAT;
    let mltAngle = atan2(disk.y, disk.x);
    let nightWeight = 0.5 - 0.5 * cos(mltAngle);
    let preMidnightWeight = 0.5 - 0.5 * cos(mltAngle - 0.45);
    let postMidnightWeight = 0.5 - 0.5 * cos(mltAngle + 0.70);

    let kp = 2.6 + 0.9 * sin(C.time * 0.07) + 0.4 * sin(C.time * 0.19 + 1.2);
    let substormBurst = smoothstep(0.25, 0.95, 0.5 + 0.5 * sin(C.time * 0.13 + mltAngle * 0.5));

    let poleColatDeg = 11.0 + 0.45 * kp + 5.0 * nightWeight;
    let eqColatDeg = 14.5 + 1.25 * kp + 6.8 * nightWeight + 0.6 * sin(mltAngle * 2.0 - 0.6);
    let midColat = 0.5 * (poleColatDeg + eqColatDeg) * (PI / 180.0);
    let halfWidth = 0.5 * max(eqColatDeg - poleColatDeg, 2.5) * (PI / 180.0);

    let hemiSeed = hemi * 17.3;
    let warpBase = disk * 3.8 + vec2f(C.time * 0.06, -C.time * 0.04) + hemiSeed;
    let curl1 = aurCurl(warpBase);
    let curl2 = aurCurl(warpBase * 2.1 + curl1 * 1.1 + vec2f(-C.time * 0.11, C.time * 0.08));
    let warpedDisk = disk + curl1 * 0.026 + curl2 * 0.013;

    let warpedColat = length(warpedDisk) * AURORA_MAX_COLAT;
    let warpedAngle = atan2(warpedDisk.y, warpedDisk.x);

    let ovalSigned = (warpedColat - midColat) / max(halfWidth, 1e-4);
    let arcWave1 = 0.24 * sin(warpedAngle * 5.0 - C.time * 0.35 + curl1.x * 3.5);
    let arcWave2 = 0.18 * cos(warpedAngle * 9.0 + C.time * 0.28 + curl2.y * 4.0);
    let arc1 = exp(-sq(max(0.0, (ovalSigned + 0.35 + arcWave1) * 5.8)));
    let arc2 = exp(-sq((ovalSigned - 0.05 + arcWave2) * 4.6)) * 0.85;
    let arc3 = exp(-sq((ovalSigned - 0.48 - arcWave1 * 0.7) * 3.8)) * 0.55;

    let rayCoord = vec2f(warpedAngle * 42.0 + curl1.x * 8.0, warpedColat * 18.0 - C.time * 0.22);
    let rayStriation = mix(0.42, 1.35, smoothstep(0.25, 0.85, aurFbm(rayCoord)));
    let curtainEnvelope = saturate(1.0 - smoothstep(0.65, 1.02, abs(ovalSigned)));
    var discrete = (arc1 + arc2 + arc3) * curtainEnvelope * rayStriation;
    discrete *= mix(0.30, 1.35, 0.65 * preMidnightWeight + 0.35 * nightWeight);
    discrete *= (0.75 + 0.65 * substormBurst * preMidnightWeight);
    discrete = discrete / (1.0 + 0.30 * discrete);

    let diffuse = exp(-sq(ovalSigned * 1.45)) * (0.14 + 0.22 * postMidnightWeight);
    let cuspC = saturate(cos(mltAngle));
    let cusp = exp(-sq((colat - 15.0 * PI / 180.0) / (4.5 * PI / 180.0)))
               * cuspC * cuspC * cuspC * 0.25;

    let rim = 1.0 - smoothstep(0.78, 0.95, r);
    let fluxInstant = (discrete + diffuse * 0.45) * rim;
    let fluxRedTarget = (discrete * 0.65 + diffuse * 0.85 + cusp * 1.6) * rim;

    let energyNorm = saturate(discrete * 0.95 + 0.20 * nightWeight - 0.35 * cusp);

    let size = vec2f(textureDimensions(auroraPrevMap));
    let texel = 2.0 / max(size, vec2f(1.0));
    let invW = 1.0 / max(size.x, 1.0);
    let minU = hemi * 0.5 + 0.5 * invW;
    let maxU = (hemi + 1.0) * 0.5 - 0.5 * invW;
    let uvR = vec2f(clamp(i.uv.x + texel.x, minU, maxU), i.uv.y);
    let uvL = vec2f(clamp(i.uv.x - texel.x, minU, maxU), i.uv.y);
    let uvU = vec2f(i.uv.x, saturate(i.uv.y + texel.y));
    let uvD = vec2f(i.uv.x, saturate(i.uv.y - texel.y));

    let prev = prevAurora(i.uv);
    let prevRedBlur = 0.25 * (prevAurora(uvR).a + prevAurora(uvL).a +
                              prevAurora(uvU).a + prevAurora(uvD).a);

    var fluxGreen = fluxInstant;
    var fluxRed = fluxRedTarget;
    if (C.resetAurora < 0.5 && C.deltaTime > 0.0) {
        let dt = min(C.deltaTime, 0.1);
        let prevRed = mix(prev.a, prevRedBlur, saturate(dt * 60.0));

        let decayG = exp(-dt / 0.7937);
        let decayR = exp(-dt / 45.0);
        fluxGreen = mix(fluxInstant, prev.b, decayG);
        fluxRed = mix(fluxRedTarget, prevRed, decayR);
    }

    return vec4f(fluxInstant, energyNorm, fluxGreen, fluxRed);
}

fn sampleAuroraFootprint(pLocal: vec3f, g: GeoFrame, mip: f32) -> vec4f {
    let r = length(pLocal);
    let dir = pLocal / max(r, 1e-6);
    let sinLat = dot(dir, g.m);
    let hemi = select(1.0, 0.0, sinLat >= 0.0);
    let colat = acos(clamp(abs(sinLat), 0.0, 1.0));

    let sinColatFoot = sin(colat) * sqrt(clamp(AURORA_REF_R / max(r, 1e-4), 0.55, 1.15));
    let colatFoot = asin(clamp(sinColatFoot, 0.0, 1.0));
    if (colatFoot >= AURORA_MAX_COLAT) { return vec4f(0.0); }

    let eqProj = vec2f(dot(dir, g.noon), dot(dir, g.dusk));
    let eqLen = length(eqProj);
    var disk = vec2f(0.0);
    if (eqLen > 1e-5) {
        disk = (eqProj / eqLen) * (colatFoot / AURORA_MAX_COLAT);
    }
    let uv = vec2f((disk.x * 0.5 + 0.5 + hemi) * 0.5, disk.y * 0.5 + 0.5);
    return textureSampleLevel(auroraMap, lutSampler, uv, mip);
}

fn evaluateAuroraVolume(pWorld: vec3f, sunDir: vec3f, g: GeoFrame) -> vec3f {
    let pLocal = toEarthLocal(pWorld - PLANET_CENTER);
    let fp = sampleAuroraFootprint(pLocal, g, 0.0);
    if (max(fp.r, max(fp.b, fp.a)) < 0.002) { return vec3f(0.0); }

    let altKm = (ellipsoidAltitude(pLocal) * WORLD_TO_KM) / AURORA_ALT_SCALE;
    if (altKm < AURORA_MIN_KM || altKm > AURORA_MAX_KM) { return vec3f(0.0); }

    let energy = fp.g;
    let peakKm = mix(132.0, 98.0, energy);
    let dz = altKm - peakKm;
    let scaleH = select(mix(28.0, 20.0, energy), 7.5, dz < 0.0);
    let depProfile = exp(-abs(dz) / scaleH) * smoothstep(AURORA_MIN_KM, AURORA_MIN_KM + 10.0, altKm);

    let w5577 = depProfile * smoothstep(86.0, 102.0, altKm) * fp.b;

    let borderBand = exp(-sq((altKm - 94.0) / 7.0)) * smoothstep(83.0, 89.0, altKm);
    let wBorder = borderBand * fp.r * smoothstep(0.25, 0.85, energy) * 0.70;

    let redPeakKm = mix(225.0, 205.0, energy);
    let redScale = select(48.0, 24.0, altKm < redPeakKm);
    let w6300 = exp(-abs(altKm - redPeakKm) / redScale) * smoothstep(145.0, 202.0, altKm) *
                fp.a * mix(0.55, 0.22, energy);

    let sunLocal = normalize(toEarthLocal(sunDir));
    let twilightSide = saturate(0.25 - dot(normalize(pLocal), sunLocal) * 3.5);
    var sunlitCrown = 0.0;
    if (altKm > 165.0 && twilightSide > 0.01) {
        let shadow = rayEllipsoid(pWorld, sunDir, GROUND_RADII);
        if (!(shadow.hit && shadow.nearT > 0.0)) {
            sunlitCrown = smoothstep(165.0, 225.0, altKm) * exp(-(altKm - 225.0) / 60.0)
                        * twilightSide * fp.r * 0.35;
        }
    }

    return AURORA_COL_5577 * w5577
         + AURORA_COL_6300 * w6300
         + AURORA_COL_N2_BORDER * wBorder
         + AURORA_COL_SUNLIT * sunlitCrown;
}

fn ignDither(pixelPos: vec2f) -> f32 {
    return fract(52.9829189 * fract(dot(pixelPos, vec2f(0.06711056, 0.00583715))));
}

fn integrateAurora(rayDir: vec3f, sunDir: vec3f, hitsGround: bool,
                   totalExtinction: vec3f, pixelPos: vec2f) -> vec3f {
    let g = geomagneticFrame(sunDir);

    const rMaxEq = EARTH_EQ_RADIUS + AURORA_MAX_ALT;
    const CAP_COS = 0.6427876;
    const CAP_SIN = 0.7660444;
    const rCap = rMaxEq * CAP_SIN + 0.015;
    const rCapSq = rCap * rCap;

    let oL = toEarthLocal(-PLANET_CENTER);
    let dL = toEarthLocal(rayDir);
    let cN = g.m * (rMaxEq * CAP_COS);
    let ocN = oL - cN;
    let ocS = oL + cN;
    let projN = dot(ocN, dL);
    let projS = dot(ocS, dL);
    let d2N = dot(ocN, ocN) - projN * projN;
    let d2S = dot(ocS, ocS) - projS * projS;
    if (d2N > rCapSq && d2S > rCapSq) { return vec3f(0.0); }

    let aurOuter = rayEllipsoid(vec3f(0.0), rayDir, AURORA_MAX_RADII);
    if (!aurOuter.hit) { return vec3f(0.0); }

    let aurInner = rayEllipsoid(vec3f(0.0), rayDir, AURORA_MIN_RADII);
    let hitsAurInner = aurInner.hit && aurInner.nearT > aurOuter.nearT;

    let seg0Start = max(aurOuter.nearT, 0.0);
    let seg0End = select(aurOuter.farT, aurInner.nearT, hitsAurInner);
    if (seg0End <= seg0Start) { return vec3f(0.0); }

    let jitter = ignDither(pixelPos);
    let farTrans = exp(-totalExtinction);
    var accum = vec3f(0.0);
    const RADIANCE_SCALE = 0.000055 * (WORLD_TO_KM / AURORA_ALT_SCALE);

    const STEPS_0 = 18;
    let dt0 = (seg0End - seg0Start) / f32(STEPS_0);
    for (var k = 0; k < STEPS_0; k++) {
        let u = (f32(k) + jitter) / f32(STEPS_0);
        let t = seg0Start + (seg0End - seg0Start) * u;
        var atten = vec3f(1.0);
        if (!hitsAurInner) { atten = mix(vec3f(1.0), farTrans, u); }
        accum += evaluateAuroraVolume(rayDir * t, sunDir, g) * atten * dt0;
    }

    if (hitsAurInner && !hitsGround) {
        let seg1Start = max(aurInner.farT, 0.0);
        let seg1End = aurOuter.farT;
        if (seg1End > seg1Start) {
            const STEPS_1 = 12;
            let dt1 = (seg1End - seg1Start) / f32(STEPS_1);
            for (var k = 0; k < STEPS_1; k++) {
                let t = seg1Start + (seg1End - seg1Start) * ((f32(k) + jitter) / f32(STEPS_1));
                accum += evaluateAuroraVolume(rayDir * t, sunDir, g) * farTrans * dt1;
            }
        }
    }

    return accum * RADIANCE_SCALE;
}

fn auroraSurfaceBounce(surfacePosition: vec3f, sunDir: vec3f) -> vec3f {
    let g = geomagneticFrame(sunDir);
    let fp = sampleAuroraFootprint(toEarthLocal(surfacePosition - PLANET_CENTER), g, 4.0);
    return (AURORA_COL_5577 * fp.b + AURORA_COL_6300 * fp.a * 0.25) * 0.0025;
}

struct Scatter {
    color: vec3f,
    trans: vec3f,
}

fn atmosphereScattering(viewRayDirection: vec3f, sunDir: vec3f, pixelPos: vec2f) -> Scatter {
    let rayDir = normalize(viewRayDirection);
    let outer = rayEllipsoid(vec3f(0.0), rayDir, ATMOS_RADII);

    var hitsGround = false;
    var integrated = vec3f(0.0);
    var totalExtinction = vec3f(0.0);
    var transmittance = vec3f(1.0);

    if (outer.hit) {
        let ground = rayEllipsoid(vec3f(0.0), rayDir, GROUND_RADII);
        hitsGround = ground.hit && ground.nearT > outer.nearT;
        let rayEnd = select(outer.farT, ground.nearT, hitsGround);
        let rayStart = max(outer.nearT, 0.0);

        if (rayEnd - rayStart > 0.00001) {
            const VIEW_STEPS = 20;
            var opticalViewR = 0.0;
            var opticalViewM = 0.0;
            var opticalViewO = 0.0;

            let cosine = dot(rayDir, sunDir);
            let phaseR = rayleighPhase(cosine);
            let phaseM = miePhase(cosine);

            var closestViewT = rayEnd;
            if (!hitsGround) {
                closestViewT = clamp(dot(PLANET_CENTER, rayDir), rayStart, rayEnd);
            }

            for (var k = 0; k < VIEW_STEPS; k++) {
                let u0 = f32(k) / f32(VIEW_STEPS);
                let u1 = f32(k + 1) / f32(VIEW_STEPS);
                let t0 = clusteredDistance(u0, rayStart, rayEnd, closestViewT);
                let t1 = clusteredDistance(u1, rayStart, rayEnd, closestViewT);
                let t = clusteredDistance((u0 + u1) * 0.5, rayStart, rayEnd, closestViewT);
                let sampleStep = max(t1 - t0, 0.0) / ATMOS_THICKNESS;
                let samplePoint = rayDir * t;
                let altitude = ellipsoidAltitude(toEarthLocal(samplePoint - PLANET_CENTER));
                let densityR = rayleighDensity(altitude);
                let densityM = mieDensity(altitude);
                let densityO = ozoneDensity(altitude);

                let sunDepth = sunOpticalDepth(samplePoint, sunDir);
                let sunExtinction = BETA_R * sunDepth.x + BETA_M_EXT * sunDepth.y + BETA_O * sunDepth.z;
                let sunTransmittance = exp(-sunExtinction);

                let viewExtinction = BETA_R * opticalViewR + BETA_M_EXT * opticalViewM + BETA_O * opticalViewO;
                let viewTransmittance = exp(-viewExtinction);
                let scattering = BETA_R * (densityR * phaseR) + BETA_M_SCA * (densityM * phaseM);
                integrated += viewTransmittance * sunTransmittance * scattering * sampleStep;

                opticalViewR += densityR * sampleStep;
                opticalViewM += densityM * sampleStep;
                opticalViewO += densityO * sampleStep;
            }

            totalExtinction = BETA_R * opticalViewR + BETA_M_EXT * opticalViewM + BETA_O * opticalViewO;
            transmittance = exp(-totalExtinction);
        }
    }

    let auroraGlow = integrateAurora(rayDir, sunDir, hitsGround, totalExtinction, pixelPos);

    if (!hitsGround) {
        let grey = dot(transmittance, vec3f(0.2126, 0.7152, 0.0722));
        transmittance = mix(vec3f(grey), transmittance, LIMB_TINT);
    }
    return Scatter(integrated * (3.2 * 0.94) + auroraGlow, mix(vec3f(1.0), transmittance, 0.94));
}

fn viewRayFromPixel(pixel: vec2f) -> vec3f {
    let ndc = vec2f((pixel.x / max(C.width, 1.0)) * 2.0 - 1.0,
                    1.0 - (pixel.y / max(C.height, 1.0)) * 2.0);
    let aspect = C.width / max(C.height, 1.0);
    return normalize(vec3f(ndc.x * aspect * 0.5, ndc.y * 0.5, 1.0));
}

fn solarDiskVisibility(surfaceCosine: f32, angularRadius: f32) -> f32 {
    if (surfaceCosine >= angularRadius) { return 1.0; }
    if (surfaceCosine <= -angularRadius) { return 0.0; }
    let x = clamp(surfaceCosine / angularRadius, -1.0, 1.0);
    return (acos(-x) + x * sqrt(max(1.0 - x * x, 0.0))) / PI;
}

fn solarDiskIrradiance(surfaceCosine: f32, angularRadius: f32) -> f32 {
    if (surfaceCosine >= angularRadius) { return surfaceCosine; }
    if (surfaceCosine <= -angularRadius) { return 0.0; }
    let x = clamp(surfaceCosine / angularRadius, -1.0, 1.0);
    let root = sqrt(max(1.0 - x * x, 0.0));
    let integral = x * (0.5 * PI + asin(x)) + x * x * root +
                   (2.0 / 3.0) * root * root * root;
    return max(0.0, angularRadius * integral / PI);
}

// fallback without dual-source blending
@fragment
fn atmosPs(i: V) -> @location(0) vec4f {
    let s = atmosphereScattering(viewRayFromPixel(i.pos.xy), SUN_DIR, i.pos.xy);
    return vec4f(s.color, dot(s.trans, vec3f(0.2126, 0.7152, 0.0722)));
}

fn earthShadowOnMoon(moonPos: vec3f, sunDir: vec3f) -> vec3f {
    let oL = toEarthLocal(moonPos - PLANET_CENTER);
    let dL = toEarthLocal(sunDir);

    let oS = oL / GROUND_RADII;
    let dS = dL / GROUND_RADII;
    let tClosest = -dot(oS, dS) / max(dot(dS, dS), 1e-12);
    if (tClosest <= 0.0) { return vec3f(1.0); }

    let pClosestS = oS + dS * tClosest;
    let rNorm = length(pClosestS);

    var nSphere = vec3f(0.0, 1.0, 0.0);
    if (rNorm > 1e-5) { nSphere = pClosestS / rNorm; }
    let pSurf = nSphere * GROUND_RADII;
    let nSurf = normalize(nSphere / GROUND_RADII);

    var altitude = (rNorm - 1.0) * length(pSurf);
    if (rNorm >= 0.85) { altitude = ellipsoidAltitude(oL + dL * tClosest); }

    const PENUMBRA_HALF_ANGLE = 0.045;
    let directFrac = solarDiskVisibility(atan2(altitude, tClosest), PENUMBRA_HALF_ANGLE);
    if (directFrac >= 0.9999) { return vec3f(1.0); }

    let umbraEdgeNorm = max(1.0 - (tClosest * PENUMBRA_HALF_ANGLE) / length(pSurf), 0.05);
    let u = saturate(1.0 - rNorm / umbraEdgeNorm);

    let hKm = -7.5 * log(0.02 + 0.80 * u);
    let alt = hKm * (ATMOS_THICKNESS / WORLD_TO_KM);

    let tangentDirWorld = fromEarthLocal(normalize(dL - nSurf * dot(nSurf, dL)));
    let tangentPosWorld = PLANET_CENTER + fromEarthLocal(pSurf + nSurf * alt);
    let limbDepth = 2.0 * sunOpticalDepth(tangentPosWorld, tangentDirWorld);

    let limbTrans = exp(-(BETA_R * limbDepth.x + BETA_M_EXT * limbDepth.y + BETA_O * limbDepth.z));
    let cloudClear = smoothstep(0.0, 6.0, hKm) * 0.85 + 0.15;

    return mix(limbTrans * cloudClear * 0.045, vec3f(1.0), directFrac);
}

fn lunarLambertWeight(phaseRad: f32) -> f32 {
    var L = array<f32, 19>(
         0.946,  0.748,  0.616,  0.522,  0.435,  0.350,  0.266,  0.187,  0.118,  0.062,
         0.018, -0.012, -0.027, -0.035, -0.036, -0.037, -0.031, -0.012, -0.010);
    let pos = clamp(phaseRad * (180.0 / PI), 0.0, 180.0) * 0.1;
    let idx = clamp(i32(floor(pos)), 0, 17);
    let fracG = saturate(pos - f32(idx));
    return mix(L[idx], L[idx + 1], fracG);
}

@fragment
fn ps(i: V) -> @location(0) vec4f {
    let dx = dpdx(i.uv);
    let dy = dpdy(i.uv);
    let sun = SUN_DIR;

    var normal = normalize(i.normal);
    if (i.body == 1u) {
        let rock = textureSampleGrad(moonMap, samp, i.uv, dx, dy).rgb;
        let orbit = C.time * 0.12 + 1.0;

        let lon = (i.uv.x - 0.5) * 2.0 * PI + orbit + PI;
        let lat = (0.5 - i.uv.y) * PI;
        let moonEast = view(vec3f(cos(lon), 0.0, sin(lon)));
        let moonSouth = view(vec3f(sin(lat) * sin(lon), -cos(lat), -sin(lat) * cos(lon)));
        let relief = (textureSampleGrad(moonNormalMap, samp, i.uv, dx, dy).rg - 128.0 / 255.0) * 2.0;
        let rough = normalize(normal + relief.x * moonEast + relief.y * moonSouth);

        let toEarth = normalize(PLANET_CENTER - i.worldPos);
        let earthPhase = saturate(0.5 - 0.5 * dot(-toEarth, -sun));
        let earthshine = 0.06 * pow(earthPhase, 1.5) * saturate(dot(normal, toEarth) * 2.0);

        let toCam = normalize(-i.worldPos);
        let mu0 = saturate(dot(rough, sun));
        let mu = saturate(dot(rough, toCam));
        let lw = lunarLambertWeight(acos(clamp(dot(sun, toCam), -1.0, 1.0)));
        let lommelSeeliger = (2.0 * mu0) / max(mu0 + mu, 1e-4);
        let moonBrdf = max(mix(mu0, lommelSeeliger, lw), 0.0);

        let shadow = earthShadowOnMoon(i.worldPos, sun);
        let moonDay = moonBrdf * saturate(dot(normal, sun) * 8.0);
        return vec4f(rock * (0.002 + earthshine + shadow * moonDay * 2.2), 1.0);
    }

    let elon = (i.uv.x - 0.5) * 2.0 * PI + C.time * 0.3;
    let elat = (0.5 - i.uv.y) * PI;
    normal = fromEarthLocal(vec3f(cos(elat) * sin(elon), sin(elat), -cos(elat) * cos(elon)));
    let east = fromEarthLocal(vec3f(cos(elon), 0.0, sin(elon)));
    let south = fromEarthLocal(vec3f(sin(elat) * sin(elon), -cos(elat), -sin(elat) * cos(elon)));
    let surfacePosition = PLANET_CENTER + fromEarthLocal(geodeticSurfacePoint(elat, elon));

    let day = textureSampleGrad(earthMap, samp, i.uv, dx, dy).rgb;
    let lights = textureSampleGrad(nightMap, samp, i.uv, dx, dy).rgb;
    let water = textureSampleGrad(specMap, samp, i.uv, dx, dy).r;
    let slope = (textureSampleGrad(normalMap, samp, i.uv, dx, dy).rg - 128.0 / 255.0) * 2.0 * BUMPINESS;

    let cloudUv = i.uv - vec2f(C.time * 0.006, 0.0);
    let cloud = textureSampleGrad(cloudMap, samp, cloudUv, dx, dy).r;
    let cover = smoothstep(0.0953, 0.4770, cloud) * 0.78;

    let bumped = normalize(normal + slope.x * normalize(east) + slope.y * normalize(south));
    let horizonCosine = dot(normal, sun);
    let solarCosine = dot(bumped, sun);

    const SUN_ANGULAR_RADIUS = 0.00465;
    let horizonVisibility = solarDiskVisibility(horizonCosine, SUN_ANGULAR_RADIUS);
    let sunVisibility = solarDiskVisibility(solarCosine, SUN_ANGULAR_RADIUS) * horizonVisibility;
    let directIrradiance = solarDiskIrradiance(solarCosine, SUN_ANGULAR_RADIUS);
    let cloudIrradiance = solarDiskIrradiance(horizonCosine, SUN_ANGULAR_RADIUS);

    let twilightVisibility = smoothstep(-0.035, 0.018, solarCosine);
    let nightVisibility = 1.0 - twilightVisibility;

    var solarTransmittance = vec3f(0.0);
    if (horizonCosine > -SUN_ANGULAR_RADIUS) {
        var sampleSunDir = sun;
        if (horizonCosine < 0.0005) {
            let tangentSun = sun - normal * horizonCosine;
            let tangentLen = length(tangentSun);
            sampleSunDir = normal;
            if (tangentLen > 1e-5) {
                sampleSunDir = normalize((tangentSun / tangentLen) + normal * 0.0005);
            }
        }
        let depth = sunOpticalDepth(surfacePosition, sampleSunDir);
        solarTransmittance = exp(-(BETA_R * depth.x + BETA_M_EXT * depth.y + BETA_O * depth.z));
    }
    let daySurface = day * (0.0005 * sunVisibility + directIrradiance * horizonVisibility * 2.2) * solarTransmittance;

    let cleanLights = max(lights - 0.004, vec3f(0.0));
    let nightLights = pow(max(cleanLights, vec3f(1e-6)), vec3f(0.82)) * step(vec3f(0.0001), cleanLights) * 3.8;
    let nightSurface = nightLights * nightVisibility;

    let nightAmbient = (day * 0.015 + vec3f(0.0008, 0.0010, 0.0014)) * vec3f(0.92, 0.96, 1.02) * nightVisibility;

    let twilight = exp(-max(-solarCosine, 0.0) / 0.055) *
                   (1.0 - smoothstep(0.012, 0.075, solarCosine));
    let twilightFill = day * vec3f(0.03, 0.045, 0.08) * (0.06 * twilight);
    var ground = daySurface + nightSurface + nightAmbient + twilightFill;

    let toCamera = normalize(-surfacePosition);
    let halfway = normalize(sun + toCamera);

    const oceanWindMs = 0.5;
    const seawaterIor = 1.34;
    const sigma2 = 0.003 + 0.00512 * oceanWindMs;

    let NoH = max(dot(bumped, halfway), 1e-3);
    let NoV = max(dot(bumped, toCamera), 0.05);
    let VoH = saturate(dot(toCamera, halfway));

    let cos2 = NoH * NoH;
    let tan2 = (1.0 - cos2) / max(cos2, 1e-4);
    let sinG2 = max(1.0 - VoH * VoH, 0.0);
    let cosGq = sqrt(max(1.0 - sinG2 / (seawaterIor * seawaterIor), 0.0));

    let rs = (VoH - seawaterIor * cosGq) / max(VoH + seawaterIor * cosGq, 1e-5);
    let rp = (seawaterIor * VoH - cosGq) / max(seawaterIor * VoH + cosGq, 1e-5);

    let fresnel = 0.5 * (rs * rs + rp * rp);
    let glintRadiance = (fresnel * exp(-tan2 / sigma2)) / (4.0 * NoV * max(cos2 * cos2, 1e-4) * sigma2);
    ground += min(glintRadiance, 12.0) * 2.2 * solarTransmittance * water * sunVisibility;

    let cloudTwilight = exp(-max(-horizonCosine, 0.0) / 0.055) *
                        (1.0 - smoothstep(0.012, 0.075, horizonCosine));
    let cloudLight = 0.004 + 2.1 * cloudIrradiance * solarTransmittance + 0.05 * cloudTwilight;
    var auroraBounce = vec3f(0.0);
    if (nightVisibility > 0.001) {
        auroraBounce = auroraSurfaceBounce(surfacePosition, sun) * nightVisibility;
    }
    ground += auroraBounce * day * 0.45;

    var cloudColor = vec3f(0.91, 0.94, 1.0) * cloudLight;
    cloudColor += nightSurface * 0.12 + auroraBounce * 0.35;
    return vec4f(mix(ground, cloudColor, cover), 1.0);
}

fn sampleA(uv: vec2f) -> vec3f {
    return textureSampleLevel(texA, samp, saturate(uv), 0.0).rgb;
}

@fragment
fn bloomExtractPs(i: SkyV) -> @location(0) vec4f {
    let t = 1.0 / max(vec2f(C.width, C.height), vec2f(1.0));
    var c = (sampleA(i.uv + vec2f(-t.x, -t.y)) + sampleA(i.uv + vec2f(t.x, -t.y)) +
             sampleA(i.uv + vec2f(-t.x, t.y)) + sampleA(i.uv + vec2f(t.x, t.y))) * 0.25 * C.exposure;
    // Limit glare so overexposed Earth doesn't wash out the sky.
    c = min(c, vec3f(8.0));

    let brightness = max(c.r, max(c.g, c.b));
    var soft = clamp(brightness - BLOOM_THRESHOLD + BLOOM_KNEE, 0.0, 2.0 * BLOOM_KNEE);
    soft = (soft * soft) / (4.0 * BLOOM_KNEE + 0.00001);
    let contrib = max(soft, brightness - BLOOM_THRESHOLD) / max(brightness, 0.00001);
    return vec4f(c * contrib, 1.0);
}

fn bloomBlur(uv: vec2f, dir: vec2f) -> vec4f {
    var weights = array<f32, 5>(0.227027, 0.1945946, 0.1216216, 0.054054, 0.016216);
    var sum = sampleA(uv) * weights[0];
    for (var k = 1; k < 5; k++) {
        let off = dir * f32(k);
        sum += sampleA(uv + off) * weights[k];
        sum += sampleA(uv - off) * weights[k];
    }
    return vec4f(sum, 1.0);
}

@fragment
fn bloomBlurHPs(i: SkyV) -> @location(0) vec4f {
    return bloomBlur(i.uv, vec2f(4.0 / max(C.width, 1.0), 0.0));
}

@fragment
fn bloomBlurVPs(i: SkyV) -> @location(0) vec4f {
    return bloomBlur(i.uv, vec2f(0.0, 4.0 / max(C.height, 1.0)));
}

const ACESInputMat = mat3x3f(
    0.59719, 0.35458, 0.04823,
    0.07600, 0.90834, 0.01566,
    0.02840, 0.13383, 0.83777);

const ACESOutputMat = mat3x3f(
     1.60475, -0.53108, -0.07367,
    -0.10208,  1.10813, -0.00605,
    -0.00327, -0.07276,  1.07602);

fn RRTAndODTFit(v: vec3f, peak: f32) -> vec3f {
    let a = v * (v + 0.0245786) - 0.000090537;
    let b = v * (v / peak + 0.4329510) + 0.238081;
    return a / b;
}

fn ACESFittedPeak(input: vec3f, peak: f32) -> vec3f {
    var color = max(input, vec3f(0.0)) * ACESInputMat;
    color = RRTAndODTFit(color, peak) * ACESOutputMat;
    return clamp(color, vec3f(0.0), vec3f(peak));
}

fn linearToSrgb(input: vec3f) -> vec3f {
    let c = max(input, vec3f(0.0));
    let lo = c * 12.92;
    let hi = 1.055 * pow(max(c, vec3f(0.0031308)), vec3f(1.0 / 2.4)) - 0.055;
    return mix(lo, hi, step(vec3f(0.0031308), c));
}

fn sampleChromatic(uv: vec2f, dir: vec2f, dist: vec3f) -> vec3f {
    return vec3f(
        textureSampleLevel(texB, samp, saturate(uv + dir * dist.r), 0.0).r,
        textureSampleLevel(texB, samp, saturate(uv + dir * dist.g), 0.0).g,
        textureSampleLevel(texB, samp, saturate(uv + dir * dist.b), 0.0).b);
}

fn edgeFade(uv: vec2f) -> f32 {
    let f = smoothstep(vec2f(0.0), vec2f(0.02), uv) *
            (1.0 - smoothstep(vec2f(0.98), vec2f(1.0), uv));
    return f.x * f.y;
}

fn computeLensFlare(uv: vec2f) -> vec3f {
    let flipped = 1.0 - uv;
    let ghostVec = (vec2f(0.5) - flipped) * FLARE_DISPERSAL;
    let gvLen = length(ghostVec);
    var dir = vec2f(1.0, 0.0);
    if (gvLen > 1e-5) { dir = ghostVec / gvLen; }
    let haloVec = dir * FLARE_HALO_WIDTH;
    let distortion = vec3f(-0.008, 0.0, 0.008);

    var ghosts = vec3f(0.0);
    for (var i = 0; i < 4; i++) {
        let offset = flipped + ghostVec * f32(i);
        var weight = length(vec2f(0.5) - offset) / 0.7071;
        weight = pow(saturate(1.0 - weight), 4.0) * edgeFade(offset);
        ghosts += sampleChromatic(offset, dir, distortion) * weight;
    }

    let haloUv = flipped + haloVec;
    var haloWeight = length(vec2f(0.5) - haloUv) / 0.7071;
    haloWeight = pow(saturate(1.0 - haloWeight), 5.0) * edgeFade(haloUv);
    let halo = sampleChromatic(haloUv, dir, distortion) * haloWeight;

    return ghosts * FLARE_GHOST_INTENSITY + halo * FLARE_HALO_INTENSITY;
}

@fragment
fn toneMapPs(i: SkyV) -> @location(0) vec4f {
    var hdr = textureLoad(texA, vec2i(i.pos.xy), 0).rgb * C.exposure;
    hdr += textureSampleLevel(texB, samp, saturate(i.uv), 0.0).rgb * BLOOM_INTENSITY;
    hdr += computeLensFlare(i.uv);
    let peak = select(1.0 / 0.983729, C.hdrPeakRatio, C.isHdr > 0.5);
    var mapped = ACESFittedPeak(hdr, peak);

    if (C.isHdr > 0.5) {
        mapped *= C.scRgbScale;
    } else {
        mapped = saturate(mapped);
    }
    if (C.encodeSrgb > 0.5) {
        mapped = linearToSrgb(mapped);
    }
    return vec4f(mapped, 1.0);
}
