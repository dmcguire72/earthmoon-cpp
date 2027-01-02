#ifndef CONSTANTS_HLSLI
#define CONSTANTS_HLSLI

#include "globals.hlsli"

static const float PI = 3.14159265;
static const float TWO_PI = 2.0 * PI;
static const float DAY_IN_SECOND = 86400.0;
static const float TIME_SCALE = DAY_IN_SECOND / 15.0;
static const float WORLD_TO_KM = 4900.769;
static const float SUN_E_OVER_PI = 2.2;

//    0.0      = march equinox   (~mar 20, declination   0°)
//    0.5 * PI = june solstice   (~jun 21, declination +23.44°)
//    PI       = sept equinox    (~sep 22, declination   0°)
//    1.5 * PI = dec solstice    (~dec 21, declination -23.44°)
static const float SUN_ECL_LON_0 = 1.5 * PI + 7.0 * PI / 182.15; // late dec

static const float SUN_RADIUS_RAD = 0.00465;      // angular radius from 1 AU
static const float EARTH_FLATTENING = 1.0 / 298.257223563;
static const float EARTH_EQ_RADIUS = 6378.137 / WORLD_TO_KM;
static const float EARTH_POLAR_RADIUS = EARTH_EQ_RADIUS * (1.0 - EARTH_FLATTENING);
static const float EARTH_E2 = EARTH_FLATTENING * (2.0 - EARTH_FLATTENING);
static const float EARTH_LON_OFFSET = 75.2 * PI / 180.0;
static const float EARTH_OBLIQUITY       = 23.439 * PI / 180.0;
static const float EARTH_SIDEREAL_DAY    = 86164.0905;
static const float EARTH_TROPICAL_YEAR = 365.2422 * 86400.0; // equinox -> equinox
static const float EARTH_ORBIT_ECC     = 0.0167;
static const float EARTH_PERIHELION_L  = 283.0 * PI / 180.0; // ~Jan 3 ecliptic longitude
static const float EARTH_SPIN_0  = -SUN_ECL_LON_0;              // solar noon facing camera at t = 0
static const float MOON_RADIUS = 1737.4 / WORLD_TO_KM;
static const float MOON_ORBIT_RADIUS = 384400.0 / WORLD_TO_KM; // 78.4367
static const float MOON_SEMIMAJOR_AXIS   = 384400.0 / WORLD_TO_KM;
static const float MOON_ECCENTRICITY     = 0.0549;
static const float MOON_INCLINATION_EC   = 5.145 * PI / 180.0;
static const float MOON_SPEED = TWO_PI / 89428.3;
static const float MOON_ORBIT_OFFSET = 0.0;
static const float MOON_ANOMALISTIC_MON  = 27.55455 * 86400.0;
static const float MOON_DRACONIC_MONTH   = 27.21222 * 86400.0;
static const float MOON_NODAL_PRECESSION = 6793.48  * 86400.0;
static const float MOON_MEAN_ANOMALY_0   = 0.0;
static const float MOON_ARG_PERIGEE_0    = 0.0;
static const float MOON_ASC_NODE_0       = 0.0;
static const float CAMERA_DIST = 8.6035;
static const float GOES_HALF_FOV_RAD = 0.151872;
static const float GOES_TAN_HALF_FOV = tan(GOES_HALF_FOV_RAD); // ~0.153050
static const float GOES_FOCAL = 1.0 / GOES_TAN_HALF_FOV;       // ~6.53380
static const float BETA_M_SCA = 19.59;
static const float BETA_M_EXT = 20.62;
static const float3 BETA_R = float3(25.09, 59.46, 148.62);
static const float3 BETA_O = float3(3.19, 9.22, 0.417);
static const float ATMOS_THICKNESS = 1.0;   // 1 = physical, ~127 km shell
static const float ATMOS_HEIGHT = 0.026 * ATMOS_THICKNESS;
static const float RAYLEIGH_SCALE_HEIGHT = 0.0016324 * ATMOS_THICKNESS; // 8.0 km
static const float MIE_SCALE_HEIGHT = 0.00024486 * ATMOS_THICKNESS;     // 1.2 km
static const float3 GROUND_RADII = float3(EARTH_EQ_RADIUS, EARTH_POLAR_RADIUS, EARTH_EQ_RADIUS);
static const float3 ATMOS_RADII = GROUND_RADII + ATMOS_HEIGHT;
static const float LUT_RC_MIN = (EARTH_POLAR_RADIUS * EARTH_POLAR_RADIUS) / EARTH_EQ_RADIUS;
static const float LUT_RC_MAX = (EARTH_EQ_RADIUS * EARTH_EQ_RADIUS) / EARTH_POLAR_RADIUS;

static const float PLANET_DIST = 9.43;
static const float JUPITER_POLAR = 66854.0 / 71492.0; // polar / equatorial radius
static const float SATURN_POLAR = 54364.0 / 60268.0;
static const float URANUS_POLAR = 24973.0 / 25559.0;
static const float NEPTUNE_POLAR = 24341.0 / 24764.0;

#endif
