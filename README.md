# Earth and Moon Simulator

This program simulates the way the earth and moon look.

Some things are very realistic, some things have not been considered yet.

## Preview (sped up because upload limits)

https://github.com/user-attachments/assets/ae702de3-d4fb-4779-bfcc-60d1113de4ec

## Performance

On a low end machine (RTX 3050 6GB, Core i7-7700) at 1080p 120hz with 8K textures the GPU usage is in high 40s to low 60s, with total vram at about half.

## Features

- Dynamic exposure (scrollwheel moves exposure by 1/3 stop)
- Native HDR/SDR Rendering
- Peak-normalized ACES color toning pipeline
- WGS84 Oblate Ellipsoid Earth (computes earth as it's actual shape)
- Tidally Locked Moon & Earthshine onto the moon
- Earth shadow casted onto the moon
- Physically Based Atmospheric Scattering
- Soft HDR bloom, with bias to avoid the earth washing out the background
- Chromatic Lens Flare
