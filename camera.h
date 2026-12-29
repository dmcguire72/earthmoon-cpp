#pragma once
#include <algorithm>
#include <cmath>
#include "renderer.h"

struct Vec3 { double x, y, z; };

struct Camera { Vec3 right, up, forward, center, skyRight, skyUp, skyForward;
    Vec3 moon;
    double moonSpin;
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
    if (f.body == 0) {
        const double sy = std::sin(f.cameraYaw), cy = std::cos(f.cameraYaw);
        const double sp = std::sin(f.cameraPitch), cp = std::cos(f.cameraPitch);
        c.right = {cy, 0, sy};
        c.up = {sy * sp, cp, -cy * sp};
        c.forward = {-sy * cp, sp, cy * cp};
        c.center = {0, 0, 8.6035};
        c.skyRight = c.right; c.skyUp = c.up; c.skyForward = c.forward;
        c.moon = toView(moon);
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
    return c;
}
