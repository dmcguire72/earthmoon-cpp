# Solar System Simulator

## Preview (sped up because upload limits)

https://github.com/user-attachments/assets/0f1a115c-a7fa-438d-a3a4-b0a52c1a668a

## Setup

For now, only Windows is supported.

First, build the project, using cmake:

This will also fetch assets for you.

```powershell
cmake -B build
cmake --build build
```

## Performance

On a low end machine (RTX 3050 6GB, Core i7-7700) at 1080p 120hz with 8K textures the GPU usage is in high 40s to low 60s, with total vram at about half.

## Features

- Dynamic exposure (scrollwheel moves exposure by 1/3 stop)
- Positions and orientations from NASA SPICE (CSPICE with DE440), including Earth orientation and lunar libration; `--date 2027-08-02T10:07:00` starts at any UTC time from March 1962 to 2099
- Solar eclipses: the Moon casts its geometric umbra and penumbra on Earth.
- Real stars: Hipparcos and Tycho-2 positions, V magnitudes and colors at true brightness relative to the Sun.
- Native HDR/SDR Rendering
- Peak-normalized ACES color toning pipeline
- WGS84 Oblate Ellipsoid Earth (computes earth as it's actual shape)
- Tidally Locked Moon & Earthshine onto the moon
- The Sun
  - Limb darkening, sunspots, faculae, granulation when zoomed, prominences
  - Glare, also a faint corona and plasma revealed when the Earth or Moon covers the disk
- Earth shadow casted onto the moon
- Mercury and Venus.
- Jupiter
  - Oblate shape, Hubble OPAL colors (December 2025)
  - Not modeled: zonal winds, cloud evolution, Galilean moons and their shadows, rings, aurora, lightning
- Saturn
  - Oblate shape, Hubble OPAL colors (August 2025)
  - Rings from Cassini UVIS measured optical depth
  - Ring shadows on globe, globe's shadow on the rings, ringshine and Saturnshine
  - Approximated: ring particle albedo (by region), multiple scattering
  - Not modeled: ring longitudinal structure, D/G/E rings, moons, storms
- Uranus
  - Oblate shape, Hubble OPAL cloud pattern (October 2025)
  - Ten rings with globes shadow on them
  - Approximated: southern latitudes, limb darkening, ring albedo and widths
  - Not modeled: cloud motion, dust rings, moons
- Neptune
  - Oblate shape, Hubble OPAL clouds (2026)
  - Approximated: unseen northern latitudes, limb darkening
  - Not modeled: cloud motion, rings, moons
- Mars
  - Oblate shape, MOLA relief, color scaled to the measured albedo
  - Ray-marched dust atmosphere (thinner over volcanoes, thicker in Hellas), thicker in the dusty perihelion season
  - Seasonal CO2 polar caps, aphelion cloud belt, polar hoods, volcano clouds and morning haze, driven by the Martian season
  - Not modeled: dust storms, terrain shadows, Phobos and Deimos
- Physically Based Venus rendering.
- Physically Based Atmospheric Scattering
- Satellite view: GOES-19 ABI emulation (`--no-satellite-view` to disable, or `?no-satellite-view` on web)
  - Point spread from the detector footprint and 27 cm aperture
  - Wavelength dependent mirror scatter
  - Sensor noise fitted to measured ABI signal-to-noise ratios
- 4x MSAA

## Render mode

`earth --render <file>` draws into a headless buffer (no window) and saves an image or a video.

```bash
earth --render earth.png --date 2027-08-02T10:07:00 --lat 25.5 --lon 33.2 --size 3840x2160
earth --render moon.jxr --hdr --body moon --lat 0 --lon 0 --date 2027-01-22T12:00:00
earth --render day.mp4 --duration 15 --speed 5760
earth --render day-hdr.mp4 --hdr --peak-nits 1000 --duration 15
```

## Controls

`1` Sun, `2` Mercury, `3` Venus, `4` Earth, `5` Moon, `6` Mars, `7` Jupiter, `8` Saturn, `9` Uranus, `0` Neptune (also in the Body menu). drag to orbit, scroll to change exposure, shift+scroll to zoom.

## Credits

Zooming further into Earth requires a Maptiler API key ([Terms and Conditions](https://www.maptiler.com/terms/)). Final release will require a first-time download to meet the terms of some of the licenses below.

| Asset | Source & License | Files |
| --- | --- | --- |
| **Earth day** (`earth_day`, `earth_water`) | NASA Earth Observatory, Blue Marble Next Generation (Dec 2004) | [2k](https://assets.science.nasa.gov/content/dam/science/esd/eo/images/bmng/bmng-topography/december/world.topo.200412.3x5400x2700_geo.tif), [8k](https://assets.science.nasa.gov/content/dam/science/esd/eo/images/bmng/bmng-topography/december/world.topo.200412.3x21600x10800.jpg) |
| **Earth night** (`earth_night`) | NASA Earth Observatory, Black Marble 2016 | [BlackMarble_2016_3km_geo.tif](https://assets.science.nasa.gov/content/dam/science/esd/eo/images/imagerecords/144000/144898/BlackMarble_2016_3km_geo.tif) |
| **Earth clouds** (`earth_clouds`) | NASA Visible Earth, Blue Marble: Clouds (via Internet Archive) | [VE-IMG-2432](https://archive.org/details/VE-IMG-2432) ([metadata](https://archive.org/metadata/VE-IMG-2432)) |
| **Earth elevation** (`earth_normal`, `earth_water`) | NOAA NCEI, ETOPO 2022 60s Surface Relief Model (Public Domain; DOI: [10.25921/fd45-gt74](https://doi.org/10.25921/fd45-gt74)) | [ETOPO_2022_v1_60s_N90W180_surface.tif](https://www.ngdc.noaa.gov/mgg/global/relief/ETOPO2022/data/60s/60s_surface_elev_gtif/ETOPO_2022_v1_60s_N90W180_surface.tif) |
| **Moon color** (`moon`) | [NASA SVS #4720](https://svs.gsfc.nasa.gov/4720/), CGI Moon Kit (LRO/LROC) | [4k](https://assets.science.nasa.gov/content/dam/science/cds/svs/a000000/a004700/a004720/lroc_color_16bit_srgb_4k.tif), [8k](https://assets.science.nasa.gov/content/dam/science/cds/svs/a000000/a004700/a004720/lroc_color_16bit_srgb_8k.tif) |
| **Moon height** (`moon_normal`) | NASA LRO/LOLA GDR (hosted by MIT) | [LDEM_16.IMG](https://imbrium.mit.edu/DATA/LOLA_GDR/CYLINDRICAL/IMG/LDEM_16.IMG), [LDEM_64.IMG](https://imbrium.mit.edu/DATA/LOLA_GDR/CYLINDRICAL/IMG/LDEM_64.IMG) |
| **Sun** (`sun`, `sun_prominence`) | NASA SDO browse archive (`HMIIF`, `0304`; May 3, 9, 16, & 23, 2024) | [03](https://sdo.gsfc.nasa.gov/assets/img/browse/2024/05/03/), [09](https://sdo.gsfc.nasa.gov/assets/img/browse/2024/05/09/), [16](https://sdo.gsfc.nasa.gov/assets/img/browse/2024/05/16/), [23](https://sdo.gsfc.nasa.gov/assets/img/browse/2024/05/23/) |
| **Mercury** (`mercury`) | [Solar System Scope](https://www.solarsystemscope.com/textures/), resized + converted to PNG ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)) | [2k](https://www.solarsystemscope.com/textures/download/2k_mercury.jpg), [8k](https://www.solarsystemscope.com/textures/download/8k_mercury.jpg) |
| **Mercury height** (`mercury_normal`) | USGS Astrogeology, [MESSENGER Global DEM 665m](https://astrogeology.usgs.gov/search/map/mercury_messenger_global_dem_665m) (NASA/JHUAPL/Carnegie) | [Mercury_Messenger_USGS_DEM_Global_665m_v2.tif](https://planetarymaps.usgs.gov/mosaic/Mercury_Messenger_USGS_DEM_Global_665m_v2.tif) |
| **Mars** (`mars`) | [Solar System Scope](https://www.solarsystemscope.com/textures/), resized, recolored + converted to PNG ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)) | [2k](https://www.solarsystemscope.com/textures/download/2k_mars.jpg), [8k](https://www.solarsystemscope.com/textures/download/8k_mars.jpg) |
| **Mars height** (`mars_normal`) | NASA MGS [MOLA MEGDR](https://pds-geosciences.wustl.edu/missions/mgs/megdr.html) (PDS Geosciences Node) | [16 ppd](https://pds-geosciences.wustl.edu/mgs/urn-nasa-pds-mgs_mola_topography_derived/meg016/megt90n000eb.img), [32 ppd](https://pds-geosciences.wustl.edu/mgs/urn-nasa-pds-mgs_mola_topography_derived/meg032/megt90n000fb.img) |
| **Jupiter** (`jupiter`) | Hubble [OPAL](https://archive.stsci.edu/hlsp/opal) Cycle 32 global maps (PI A. Simon; [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/); DOI: [10.17909/T9G593](https://doi.org/10.17909/T9G593)), combined into color and converted to PNG | [F631N, F502N, F467M](https://archive.stsci.edu/hlsp/opal/opal-jupiter-cycle-32) |
| **Saturn** (`saturn`) | Hubble [OPAL](https://archive.stsci.edu/hlsp/opal) Cycle 32 global maps (PI A. Simon; [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/); DOI: [10.17909/T9G593](https://doi.org/10.17909/T9G593)), combined into color and converted to PNG | [F631N, F502N, F467M](https://archive.stsci.edu/hlsp/opal/opal-saturn-cycle-32) |
| **Uranus** (`uranus`) | Hubble [OPAL](https://archive.stsci.edu/hlsp/opal) Cycle 33 global maps (PI A. Simon; [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/); DOI: [10.17909/T9G593](https://doi.org/10.17909/T9G593)), combined into color and converted to PNG | [F657N, F547M, F467M](https://archive.stsci.edu/hlsp/opal/opal-uranus-cycle-33) |
| **Neptune** (`neptune`) | Hubble [OPAL](https://archive.stsci.edu/hlsp/opal) Cycle 33 global maps (PI A. Simon; [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/); DOI: [10.17909/T9G593](https://doi.org/10.17909/T9G593)), combined into color and converted to PNG | [F657N, F547M, F467M](https://archive.stsci.edu/hlsp/opal/opal-neptune-cycle-33) |
| **Saturn's rings** (`saturn_rings`) | NASA PDS Ring-Moon Systems Node, Cassini UVIS occultation of β Centauri, 2008 (Colwell et al. 2010) | [UVIS_HSP_2008_202_BETCEN_I_TAU01KM.TAB](https://pds-rings.seti.org/holdings/volumes/COUVIS_8xxx/COUVIS_8001/data/UVIS_HSP_2008_202_BETCEN_I_TAU01KM.TAB) |
| **SPICE kernels** | NASA [NAIF](https://naif.jpl.nasa.gov/naif/data.html): DE440s, leap seconds, planetary constants, Earth and Moon orientation. Read with the [CSPICE Toolkit](https://naif.jpl.nasa.gov/naif/toolkit.html) | [generic_kernels](https://naif.jpl.nasa.gov/pub/naif/generic_kernels/) |
| **Milky Way** (`milkyway`) | [NASA SVS #4851](https://svs.gsfc.nasa.gov/4851/), Deep Star Maps 2020 (built with ESA/Gaia/DPAC Gaia DR2) | [milkyway_2020_8k_gal.exr](https://svs.gsfc.nasa.gov/vis/a000000/a004800/a004851/milkyway_2020_8k_gal.exr) |
| **Stars** (`stars.bin`) | ESA [Hipparcos (I/239)](https://cdsarc.cds.unistra.fr/viz-bin/cat/I/239) & [Tycho-2 (I/259)](https://cdsarc.cds.unistra.fr/viz-bin/cat/I/259) ([CC BY-NC 3.0 IGO](https://creativecommons.org/licenses/by-nc/3.0/igo/)), converted to a custom binary format | [hip_main.dat](https://vizier.cfa.harvard.edu/ftp/cats/I/239/hip_main.dat), [tyc2.dat.00–19.gz & suppl_1.dat.gz](https://vizier.cfa.harvard.edu/ftp/cats/I/259/) |
