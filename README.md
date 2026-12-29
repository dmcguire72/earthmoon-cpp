# Earth and Moon Simulator

This program simulates the way the earth and moon look.

Some things are very realistic, some things have not been considered yet.

## Preview (sped up because upload limits)

https://github.com/user-attachments/assets/d3eb92ed-13da-4bcb-94dd-7df3bb56e382

## Performance

On a low end machine (RTX 3050 6GB, Core i7-7700) at 1080p 120hz with 8K textures the GPU usage is in high 40s to low 60s, with total vram at about half.

## Features

- Dynamic exposure (scrollwheel moves exposure by 1/3 stop)
- Native HDR/SDR Rendering
- Peak-normalized ACES color toning pipeline
- WGS84 Oblate Ellipsoid Earth (computes earth as it's actual shape)
- Tidally Locked Moon & Earthshine onto the moon
- The Sun
  - Limb darkening, sunspots, faculae, granulation when zoomed, prominences
  - Glare, also a faint corona and plasma revealed when the Earth or Moon covers the disk
- Earth shadow casted onto the moon
- Mercury and Venus.
- Physically Based Venus rendering.
- Physically Based Atmospheric Scattering
- Satellite view: GOES-19 ABI emulation (`--no-satellite-view` to disable, or `?no-satellite-view` on web)
  - Point spread from the detector footprint and 27 cm aperture
  - Wavelength dependent mirror scatter
  - Sensor noise fitted to measured ABI signal-to-noise ratios
- 4x MSAA

## Controls

`1` Earth, `2` Moon, `3` Sun, `4` Mercury, `5` Venus (also in the Body menu). drag to orbit, scroll to change exposure, shift+scroll to zoom.

## Credits

Mercury texture by [Solar System Scope](https://www.solarsystemscope.com/textures/), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), resized and converted to PNG.

Zooming further into earth requires a Maptiler API key. See [Maptiler Terms and Conditions](https://www.maptiler.com/terms/).

All other imagery used is from NASA.
