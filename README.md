# cs184-star-shaders

ReShade effects for CS184.

## Layout

```
Shaders/
  Header.fxh       shared helpers (color space, luminance, depth, UI mask)
  Test.fx          debug views that exercise Header.fxh
  IncludeTest.fx   does nothing; checks that Header.fxh compiles
  DepthOfField.fx  depth of field with autofocus and half-res gather-based bokeh blur
  Bloom.fx         local-contrast bloom with optional starburst
  SSAO.fx          horizon ambient occlusion from the depth buffer
  TemporalAO.fx    same occlusion with a depth-rejected history blend
  Vignette.fx      radial edge darkening
  FilmGrain.fx     animated grain in linear light
  ColorGrading.fx  lookup-table grade (Golden Hour, Cool Dusk, Classic Film)
  AntiAliasing.fx  FXAA
  VolumetricFog.fx height fog with optional light shafts
Textures/          textures used by effects (loaded via `texture ... < source = "..."; >`)
  StarGradeLUT.png lookup table for ColorGrading.fx
Presets/           ReShade presets
  Minimal.ini      SSAO, bloom, depth of field, AA
  Cinematic.ini    SSAO, bloom, depth of field, grading, vignette, AA
  ClassicFilm.ini  bloom, depth of field, print-film grade, vignette, grain
```

New effects go in `Shaders/` as `<Name>.fx` and start with:

```hlsl
#include "ReShade.fxh"
#include "Header.fxh"
```

## Testing

ReShade runs only on Windows (DirectX 9-12, OpenGL, Vulkan).

1. Install ReShade (https://reshade.me) into a game or app and choose the default
   effect package so `ReShade.fxh` is installed.
2. Point ReShade at this repo: open the overlay (Home key), go to **Settings**, and add
   `<path to repo>\Shaders\**` to *Effect search paths* and `<path to repo>\Textures\**`
   to *Texture search paths*. You can also copy the two folders into the game's
   `reshade-shaders` folder.
3. On the **Home** tab, click **Reload** and enable **Test**. Compile errors show
   up in red next to the effect name, and the full message is in the log.
4. Switch the *Debug view* setting and check that each view matches its tooltip.
5. Turn off *Performance Mode* (bottom of the Home tab) so ReShade recompiles
   automatically when you save a file.
