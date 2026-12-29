#pragma once
#include <algorithm>
#include <cmath>
#include "renderer.h"

struct Vec3 { double x, y, z; };

struct Camera { Vec3 right, up, forward, center, skyRight, skyUp, skyForward;
    Vec3 moon;
    double moonSpin;
    Vec3 sunE0, sunAxis, sunE90;
};

namespace camera {
constexpr double kPi = 3.14159265358979, kTau = 2 * kPi, kKm = 4900.769, kDay = 86400.0, kTimeScale = 5760.0;
inline Vec3 spinY(Vec3 v, double a) {
    const double s = std::sin(a), c = std::cos(a);
    return {c * v.x - s * v.z, v.y, s * v.x + c * v.z};
}
inline double dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }

inline Vec3 Moon(double t, double* faceAngle = nullptr) {
    const double e = 0.0549, anomalistic = 27.55455 * kDay, draconic = 27.21222 * kDay;
    const double M = std::fmod(kTau * t / anomalistic, kTau);
    double E = M + e * std::sin(M);
    for (int i = 0; i < 4; ++i) E -= (E - e * std::sin(E) - M) / (1 - e * std::cos(E));
    const double r = 384400.0 / kKm * (1 - e * std::cos(E));
    const double u = std::atan2(std::sqrt(1 - e * e) * std::sin(E), std::cos(E) - e) +
                     kTau * t * (1 / draconic - 1 / anomalistic);
    Vec3 p{std::sin(u) * r, 0, -std::cos(u) * r};
    const double incline = 5.145 * kPi / 180, tilt = 23.439 * kPi / 180;
    p = {p.x * std::cos(incline), p.x * std::sin(incline), p.z};
    const double node = -kTau * t / (6793.48 * kDay);
    p = spinY(p, node);
    if (faceAngle) *faceAngle = u - std::atan2(std::sqrt(1 - e * e) * std::sin(E), std::cos(E) - e) + M + node;
    return {std::cos(tilt) * p.x - std::sin(tilt) * p.y, std::sin(tilt) * p.x + std::cos(tilt) * p.y, p.z};
}

inline Vec3 fromEcliptic(Vec3 e) {
    const double tilt = 23.439 * kPi / 180;
    const Vec3 p{e.y, e.z, -e.x};
    return {std::cos(tilt) * p.x - std::sin(tilt) * p.y, std::sin(tilt) * p.x + std::cos(tilt) * p.y, p.z};
}

inline double SunLongitude(double t) {
    const double start = 1.5 * kPi + 7 * kPi / 182.15, perihelion = 283.0 * kPi / 180;
    const double M = start - perihelion + kTau * t / (365.2422 * kDay);
    return perihelion + M + 2 * 0.0167 * std::sin(M) + 1.25 * 0.0167 * 0.0167 * std::sin(2 * M);
}

struct SunFrame { Vec3 e0, axis, e90; };

inline SunFrame Sun(double t) {
    const double incline = 7.25 * kPi / 180, node = 75.76 * kPi / 180;
    const Vec3 n{std::cos(node), std::sin(node), 0};
    const Vec3 m{-std::sin(node) * std::cos(incline), std::cos(node) * std::cos(incline), std::sin(incline)};
    const Vec3 axis{std::sin(incline) * std::sin(node), -std::sin(incline) * std::cos(node), std::cos(incline)};
    const double earth0 = SunLongitude(0) + kPi; // heliocentric longitude of the Earth
    const Vec3 toEarth{std::cos(earth0), std::sin(earth0), 0};
    const double angle = std::atan2(dot(toEarth, m), dot(toEarth, n)) + kTau * t / (25.38 * kDay);
    auto meridian = [&](double a) {
        return fromEcliptic({std::cos(a) * n.x + std::sin(a) * m.x, std::cos(a) * n.y + std::sin(a) * m.y,
                             std::sin(a) * m.z});
    };
    return {meridian(angle), fromEcliptic(axis), meridian(angle + kPi / 2)};
}
}  // namespace camera

inline Camera ComputeCamera(const FrameState& f) {
    using namespace camera;
    Camera c;
    const double now = f.time * kTimeScale;
    const double spin = -(1.5 * kPi + 7 * kPi / 182.15) - kTau * now / 86164.0905;
    double face = 0;
    const Vec3 moon = spinY(Moon(now, &face), spin);
    c.moonSpin = std::fmod(face + spin + kPi, kTau);
    auto toView = [&c](Vec3 v) { return Vec3{dot(v, c.right), dot(v, c.up), dot(v, c.forward)}; };
    const SunFrame sun = Sun(now);
    auto placeSun = [&](double earthSpin) {
        c.sunE0 = toView(spinY(sun.e0, earthSpin));
        c.sunAxis = toView(spinY(sun.axis, earthSpin));
        c.sunE90 = toView(spinY(sun.e90, earthSpin));
    };
    if (f.body == 2) {
        const double lambda = SunLongitude(now);
        const Vec3 earth = fromEcliptic({-std::cos(lambda), -std::sin(lambda), 0});
        const double lon = std::atan2(dot(earth, sun.e90), dot(earth, sun.e0)) + f.cameraYaw;
        const double lat = std::clamp(std::asin(dot(earth, sun.axis)) + f.cameraPitch, -1.55, 1.55);
        auto around = [&](double a, double b) {
            return Vec3{a * sun.e0.x + b * sun.e90.x, a * sun.e0.y + b * sun.e90.y, a * sun.e0.z + b * sun.e90.z};
        };
        const Vec3 flat = around(std::cos(lon), std::sin(lon));
        const Vec3 obs{std::cos(lat) * flat.x + std::sin(lat) * sun.axis.x,
                       std::cos(lat) * flat.y + std::sin(lat) * sun.axis.y,
                       std::cos(lat) * flat.z + std::sin(lat) * sun.axis.z};
        c.forward = {-obs.x, -obs.y, -obs.z};
        c.right = around(-std::sin(lon), std::cos(lon));
        c.up = {c.forward.y * c.right.z - c.forward.z * c.right.y, c.forward.z * c.right.x - c.forward.x * c.right.z,
                c.forward.x * c.right.y - c.forward.y * c.right.x};
        c.skyRight = c.right; c.skyUp = c.up; c.skyForward = c.forward;
        c.center = {0, 0, 8.6035};
        c.moon = toView(moon);
        placeSun(0.0);
        return c;
    }
    if (f.body == 0) {
        const double sy = std::sin(f.cameraYaw), cy = std::cos(f.cameraYaw);
        const double sp = std::sin(f.cameraPitch), cp = std::cos(f.cameraPitch);
        c.right = {cy, 0, sy};
        c.up = {sy * sp, cp, -cy * sp};
        c.forward = {-sy * cp, sp, cy * cp};
        c.center = {0, 0, 8.6035};
        c.skyRight = c.right; c.skyUp = c.up; c.skyForward = c.forward;
        c.moon = toView(moon);
        placeSun(spin);
        return c;
    }

    const Vec3 ref = Moon(f.holdEarth ? now : f.anchorTime * kTimeScale);

    const double lon = std::atan2(ref.x, -ref.z) + 0.19 + f.cameraYaw;
    const double lat = std::clamp(std::asin(ref.y / std::sqrt(dot(ref, ref))) + f.cameraPitch, -1.5, 1.5);
    const Vec3 fwd{-std::cos(lat) * std::sin(lon), -std::sin(lat), std::cos(lat) * std::cos(lon)};
    const double flat = std::hypot(fwd.x, fwd.z);
    const Vec3 right{fwd.z / flat, 0, -fwd.x / flat};
    const Vec3 up{fwd.y * right.z - fwd.z * right.y, fwd.z * right.x - fwd.x * right.z,
                  fwd.x * right.y - fwd.y * right.x};
    c.skyRight = right; c.skyUp = up; c.skyForward = fwd;
    c.right = spinY(right, spin); c.up = spinY(up, spin); c.forward = spinY(fwd, spin);
    c.moon = toView(moon);

    c.center = {-c.moon.x, -c.moon.y, 3.33 - c.moon.z};
    placeSun(spin);
    return c;
}
