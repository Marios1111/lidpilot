# LidPilot notebook plates

The two views share an original 345 × 199.6 mm notebook model. The display is mounted on one horizontal spindle. Its gasket seats on the 12.5 mm deck and the keyboard clears the closed glass. The enclosure has a rolled lower tray, recessed keyboard and trackpad, machined ports, angled cooling slots, feet, camera optics and a continuous rim. The model carries no third-party logo.

## Use in the film

The production rebuild creates 3840 × 2160 straight-alpha sRGB PNGs. The JSON sidecars record camera projections in 1600 × 900 layout coordinates.

- `front.png` is the daylight perspective view. A real hole in the bezel lets the coastal scene continue through the display. The compositor performs the opening push and adds the desk contact.
- `side-000.png` through `side-093.png` are individual sunset exposures at 25 fps. Start at film frame 463. The lid begins at 30°, reaches 24.5° at local frame 38, and settles at 0° at local frame 93 (film frame 556). Hold this last pose through film frame 587.
- The side pivot sits at (224.018, 637.72). The floor is at about y728.3. The dark gasket is centered at y651.85 with the amber chamfer at y654.4.
- The optional editable `LidPilot-Notebook.blend` opens at the sunset hero angle. The generation script controls both cameras, the aperture and the lighting change.

The light body and the opening screen position let the morning coast remain the focus. In the side shot the dark shell and amber chamfer pick up the sunset. The lid closes on a monotone curve without a bounce so the seam can continue into the final horizon.

## Rebuild

The supplied macOS launcher uses Blender 5.3 with factory settings, two CPU threads and no audio. It requests a low process priority where permitted. The assembly and verification scripts use Blender’s bundled NumPy and an existing local `ffmpeg` executable.

From this directory, render to a fresh folder to preserve the production plates.

```sh
./run.sh --width 3840 --samples 18 --frames front --out rebuilt --denoise
./run.sh --width 3840 --samples 9 --frames 0-93 --out rebuilt --denoise --gate
/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13 inspect_plates.py rebuilt
```

Add `--blend` to one invocation to save `LidPilot-Notebook.blend` in the selected `--out` folder. Choose a fresh folder if a scene with that name already exists. The script always preserves it, even with `--overwrite`.

Each run checks all requested PNG and JSON names before rendering. If either file already exists, including an incomplete pair, choose a fresh folder or narrow `--frames` to new exposures. Use `--overwrite` only to replace the named generated plate pairs. Each gated run renders a new fixed base. The gate and staging files are temporary.

For four review angles, use `--frames 0,38,70,93`. To compare with a conventional full image render, omit `--gate` and choose a separate output directory. Run the verification command without Python optimization so its assertions remain active.

## Rendering and checks

The lateral camera is orthographic with a slight downward pitch. Each exposure ray-traces the animated lid, its changing reflections and shutter movement. A narrow, rolled camera gate avoids tracing most of the empty sky. The inverse roll places those samples back on the full-resolution grid. The fixed lower assembly is rendered once at frame 38, and remains present as a depth holdout for every lid exposure. This reuses the tiny static body reflections and keeps the foot contacts locked to the desk.

The full-frame comparison on the same poses measured 99.86% silhouette overlap at frame 38 and 99.99% at closure. The independent verification script measures the rendered top edge, checks the fixed base and spindle, and scans the final seam for transparent pixels. The three-digit plate numbers and the timing controls are local to the hinge shot.
