#pragma once

#include <filesystem>
#include <string>

struct Vec3 { double x, y, z; };

struct SunFrame { Vec3 e0, axis, e90; };
struct EarthFrame { Vec3 x, y, z; };

struct SkyState {
    EarthFrame earth;
    Vec3 toSun;
    double sunDistanceAu;
    SunFrame sunBody;
    Vec3 moon;
    SunFrame moonBody;
};

struct PlanetState {
    Vec3 toEarth, toSun;
    double sunDistanceAu;
    SunFrame body;
    double season = 0.0; // Mars: season Ls. Jupiter: east longitude of the red spot.
};

namespace ephemeris {

SkyState Sky(double now);
PlanetState Planet(int body, double now);

#ifdef EARTH_SPICE
void Load(const std::filesystem::path& kernelDirectory, const std::string& startUtc);
#endif
}  // namespace ephemeris
