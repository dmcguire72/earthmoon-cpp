#include "ephemeris.h"

#include <SpiceUsr.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <stdexcept>

namespace {

constexpr double kSceneKm = 4900.769;
constexpr double kAuKm = 149597870.7;
constexpr double kViewLongitude = -75.2;
const char* const kKernels[] = {
    "naif0012.tls",
    "pck00011.tpc",
    "de440s.bsp",
    "earth_combined.bpc",
    "moon_pa_de440_200625.bpc",
    "moon_de440_250416.tf",
};

double startEt = 0.0, firstEt = 0.0, lastEt = 0.0;
bool loaded = false;

void Check() {
    if (!failed_c()) return;
    SpiceChar message[1841];
    getmsg_c("LONG", sizeof message, message);
    reset_c();
    throw std::runtime_error(std::string("SPICE: ") + message);
}

Vec3 World(const double v[3]) { return {v[1], v[2], -v[0]}; }

Vec3 Unit(Vec3 v) {
    const double n = std::sqrt(v.x * v.x + v.y * v.y + v.z * v.z);
    return {v.x / n, v.y / n, v.z / n};
}

double Time(double now) {
    if (!loaded) throw std::logic_error("ephemeris used before it was loaded");
    return std::clamp(startEt + now, firstEt, lastEt);
}

SunFrame BodyAxes(const char* frame, double et) {
    double m[3][3];
    pxform_c(frame, "J2000", et, m);
    Check();
    const double e0[3] = {m[0][0], m[1][0], m[2][0]};
    const double e90[3] = {m[0][1], m[1][1], m[2][1]};
    const double pole[3] = {m[0][2], m[1][2], m[2][2]};
    return {World(e0), World(pole), World(e90)};
}

double Seen(const char* target, double et, double km[3]) {
    double lightTime = 0.0;
    spkpos_c(target, et, "J2000", "LT+S", "EARTH", km, &lightTime);
    Check();
    return lightTime;
}

double MarsSeason(double et) {
    double state[6], lightTime = 0.0, pole[3][3], normal[3], equinox[3], solstice[3];
    spkezr_c("SUN", et, "J2000", "NONE", "MARS BARYCENTER", state, &lightTime);
    pxform_c("IAU_MARS", "J2000", et, pole);
    Check();
    const double axis[3] = {pole[0][2], pole[1][2], pole[2][2]};
    vcrss_c(state, state + 3, normal);
    ucrss_c(axis, normal, equinox);
    ucrss_c(normal, equinox, solstice);
    const double ls = std::atan2(vdot_c(state, solstice), vdot_c(state, equinox));
    return ls < 0.0 ? ls + twopi_c() : ls;
}

double RedSpotLongitude(double et) {
    const double days = et / spd_c();
    const double system2 = 100.2 + 2.5 / 30.44 * (days - 9855.5);
    const double system3 = system2 + (284.95 - 43.3) + (870.536 - 870.270) * days;
    return std::remainder(-system3 * rpd_c(), twopi_c());
}

}  // namespace

namespace ephemeris {

void Load(const std::filesystem::path& kernelDirectory, const std::string& startUtc) {
    erract_c("SET", 0, const_cast<SpiceChar*>("RETURN"));
    errprt_c("SET", 0, const_cast<SpiceChar*>("NONE"));

    for (const char* name : kKernels)
        if (!std::filesystem::exists(kernelDirectory / name))
            throw std::runtime_error("missing asset: " + (kernelDirectory / name).u8string());

    const auto previous = std::filesystem::current_path();
    std::filesystem::current_path(kernelDirectory);
    for (const char* name : kKernels) {
        const std::string path = (kernelDirectory / name).lexically_normal().u8string();
        std::printf("loading %s\n", path.c_str());
        std::fflush(stdout);
        furnsh_c(name);
    }
    std::filesystem::current_path(previous);
    Check();

    str2et_c("1962-03-01T00:00:00", &firstEt);
    str2et_c("2100-01-01T00:00:00", &lastEt);
    Check();
    str2et_c(startUtc.c_str(), &startEt);
    Check();
    if (startEt < firstEt || startEt > lastEt)
        throw std::runtime_error("the start date must be between March 1962 and 2099.");
    loaded = true;
}

SkyState Sky(double now) {
    const double et = Time(now);
    SkyState s;

    double m[3][3];
    pxform_c("ITRF93", "J2000", et, m);
    Check();
    const double lon = kViewLongitude * rpd_c();
    const double east[3] = {-std::sin(lon), std::cos(lon), 0.0};
    const double north[3] = {0.0, 0.0, 1.0};
    const double away[3] = {-std::cos(lon), -std::sin(lon), 0.0};
    auto rotate = [&m](const double v[3]) {
        double out[3];
        mxv_c(m, v, out);
        return World(out);
    };
    s.earth = {rotate(east), rotate(north), rotate(away)};

    double sun[3], moon[3];
    const double sunLt = Seen("SUN", et, sun);
    s.toSun = Unit(World(sun));
    s.sunDistanceAu = vnorm_c(sun) / kAuKm;
    s.sunBody = BodyAxes("IAU_SUN", et - sunLt);

    const double moonLt = Seen("MOON", et, moon);
    const Vec3 p = World(moon);
    s.moon = {p.x / kSceneKm, p.y / kSceneKm, p.z / kSceneKm};
    s.moonBody = BodyAxes("MOON_ME_DE440_ME421", et - moonLt);
    return s;
}

PlanetState Planet(int body, double now) {
    const double et = Time(now);
    const char* name = body == 3 ? "MERCURY" : body == 4 ? "VENUS"
                     : body == 5 ? "MARS BARYCENTER"
                     : body == 6 ? "JUPITER BARYCENTER"
                     : body == 7 ? "SATURN BARYCENTER" : body == 8 ? "URANUS BARYCENTER" : "NEPTUNE BARYCENTER";
    const char* frame = body == 3 ? "IAU_MERCURY" : body == 4 ? "IAU_VENUS"
                      : body == 5 ? "IAU_MARS"
                      : body == 6 ? "IAU_JUPITER"
                      : body == 7 ? "IAU_SATURN" : body == 8 ? "IAU_URANUS" : "IAU_NEPTUNE";
    double km[3], sun[3], sunLt = 0.0;
    const double lightTime = Seen(name, et, km);

    spkpos_c("SUN", et - lightTime, "J2000", "LT", name, sun, &sunLt);
    Check();

    PlanetState p;
    const Vec3 fromEarth = Unit(World(km));
    p.toEarth = {-fromEarth.x, -fromEarth.y, -fromEarth.z};
    p.toSun = Unit(World(sun));
    p.sunDistanceAu = vnorm_c(sun) / kAuKm;
    p.body = BodyAxes(frame, et - lightTime);
    if (body == 5) p.season = MarsSeason(et - lightTime);
    if (body == 6) p.season = RedSpotLongitude(et - lightTime);
    return p;
}

}  // namespace ephemeris
