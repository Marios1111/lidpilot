# LidPilot · One last build

A 27-second narrated film for lidpilot.app. The master has 675 square-pixel frames at 3840 × 2160 and 25 fps. The 1920 × 1080 review copy comes from the same master. The picture exports use H.264 High with BT.709 video-range colour. Rendering and sound are separate so a revised mix can reuse the approved picture.

## Picture and timing

Use **frame 501 at 20.04 seconds** for the website poster. The open lid frames the sunset and no headline or panel competes with the play control. The lower edge meets the deck at frame 556, 22.24 seconds. The web address appears at 24.29 seconds.

| Time in seconds | Shot | Picture and handoff |
| --- | --- | --- |
| 0–3.5 | The open notebook | The headlands and sail continue through the clear screen. The camera pushes through the bezel. |
| 3.5–8 | The manual timer | The sun broadens into the active Keep Mac Running mode and a one-hour session. The helper requirement stays on the water. |
| 8–13.5 | Agent Tasks | A separate example starts after Codex setup. The switch moves from off to waiting. Monitoring alone does not keep the Mac awake. |
| 13.5–18.5 | The signal to look for | The native green bolt marks a local task that is keeping the Mac awake. The coastal shadow crosses the panel as the light changes. |
| 18.5–23.5 | Sunset at the hinge | The lower bezel is already the edge of the physical lid. Its spindle carries it down to the desk-bound base. The last warm edge becomes the horizon. |
| 23.5–27 | The evening coast | The official icon, wordmark and URL hold while the sun and its reflection subside. |

The clock in the panel is a captured state. The green bolt and the waiting state come from different native states. The camera follows a single coast to keep the timer and the agent example connected without turning the film into a feature list. Half-second boundaries fall between samples at 25 fps. The side view starts on frame 463 at 18.52 seconds. Its first angle change is frame 464.

## Source and provenance

The compact source set is listed in `SOURCE.txt`. Preserve its relative paths. The original source for the art and app is LidPilot revision `7c3e4a8dcf5236adfdcd5fdbc3cf0c2d5b6623b2`.

- `assets/coast.svg` is the frozen website drawing from `website/assets/coast.svg`. The loader preserves 40 shapes, including the anchored sail and pines. The film draws the gulls with articulated wings and moves the clouds, tide and reflections separately.
- `assets/icon-light.png` is the 1024-pixel original at `App/Assets.xcassets/AppIcon.appiconset/icon_512@2x.png`. The heading uses macOS system sans with Iowan Old Style italic, with Palatino and Georgia fallbacks. No fonts are bundled.
- The five `product-*.png` files are original 1480-pixel-wide, four-times-scale SwiftUI PilotPanel captures from isolated local fixtures. They show the manual mode, connected and off, waiting, and a single active local Codex request in light and dark appearances. The active task has no manual timer. Their native profiles remain attached. Chrome composites into a common sRGB canvas before conversion to video. The switch travels between captured end states. At the closest crop the capture is magnified, so the finest native labels have less detail than the vector headings.
- `blender/notebook.py` creates the original unbranded notebook and camera rig. The editable scene and transparent views can be regenerated. See [the Blender notes](blender/README.md) for the lighting, hinge and rendering checks. No external imagery, recorded desktop, user data or branded computer model is required.
- `assets/SHA256SUMS.txt` records the drawing, its generated path data, native captures and icon. Run `shasum -a 256 -c assets/SHA256SUMS.txt` here to check those files.

## Rebuild on macOS

The reference build used macOS 27.4, Blender 5.3.0 with Cycles on CPU, Chrome 159.0.8154.113, Node 24.24.0, Playwright 1.62.1 and FFmpeg and ffprobe 9.1 with libx264. The optional verification uses Python 3.12.16, NumPy 2.3.5 and Pillow 13.0.0. Blender's own scripts use its bundled Python and NumPy.

Run from this directory. Use an existing installation of Playwright in the normal Node module search path or set `LIDPILOT_NODE_LIBS` to a directory containing the `playwright` package. Set `CHROME` to the Chrome executable if it lives outside the default macOS app location. Keep FFmpeg and ffprobe on PATH. The renderer uses an isolated offline browser with no server. It reads only local image files.

For a fresh source copy, first rebuild the plates. Skip these commands when the complete original `blender/plates/` directory is present. Use a fresh directory after changing the hardware or light so the renderer cannot reuse older poses.

```sh
blender/run.sh --width 3840 --samples 18 --frames front --out plates --denoise
blender/run.sh --width 3840 --samples 9 --frames 0-93 --out plates --denoise --gate
/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13 blender/inspect_plates.py blender/plates
```

The plate folder holds one open notebook and 94 side views. Only those 95 PNGs are read by the compositor. The JSON sidecars also support geometric checks. The editable .blend file, temporary render gates, private review stills and final movies are independent of the compact source set. Add `--blend` to the second Blender command to save an editable scene beside the plates.

`index.html` hosts canvas `#c`. Await `window.ready` before using `await window.renderAt(seconds)`. The page exposes `window.TOTAL` and `window.EVENTS`. Use `?t=20.04&scale=2` for the poster at master size, or `scale=1` for 1080p. Change timing in `timeline.js`. Match any retimed hinge movement in the Blender source as well. If the underlying SVG changes, regenerate its path data with `python3 tools/import-coast.py` and review the new shapes and palette.

To export a new silent master, derive a matching review copy, and verify both, use an empty output folder. The encoder has two worker threads and streams frames without saving a full intermediate sequence.

```sh
nice -n 12 node tools/render.cjs stills --out review/references 1.48 5.64 11.56 15.80 20.04 25.56
nice -n 12 node tools/render.cjs master --out output/rebuild
nice -n 12 node tools/derive.cjs output/rebuild
python3 -B tools/verify.py output/rebuild/LidPilot-4K-silent.mp4 output/rebuild/LidPilot-1080p-silent.mp4
```

Use `node tools/render.cjs preview --out output/study` for an independent 1080p test before committing to a master render. The renderer writes `events.json` next to the movie. Use a new destination for each render. Existing stills, movies and event files are preserved. A stopped encode may leave an event file, so retry in another empty folder. The film encoders periodically check Mac power and pause on a thermal warning or when disconnected at 35% charge or below. Check conditions separately before starting any Blender batch. No process changes Mac power settings.

## Review

The verifier checks frame timestamps, dimensions and colour metadata, detects repeated or blank frames, compares six holds to reference stills and makes three contact sheets per movie. It also compares every corresponding HD and UHD frame on a common 96 × 54 RGB grid. Inspect the contact sheets for the zoom through the display, the clock-to-bolt change, the diagonal shadow over the native UI, hinge contact and the final seam-to-horizon match. Encoded byte hashes can vary across hardware, browser, font or codec revisions.

## Narration and delivery

The approved take is a single 19.12-second recording of Will from ElevenLabs. The artifact stays with the private production files. Set `VOICE` to its local MP3 path. `sound.py` checks the input digest because the cuts depend on the exact performance. It never requests new speech. Use Python with NumPy for the mix and keep FFmpeg with AAC and libx264 on PATH.

```sh
python3 -B tools/sound.py --voice "$VOICE" --events output/rebuild/events.json --out output/sound
nice -n 12 python3 -B tools/deliver.py --picture output/rebuild --mix output/sound --out output/delivery
```

The narration uses eight cuts made in pauses, without time stretching. Twelve original sound effects follow the exported animation events over a stereo surf bed. The primary contact peak lands at sample 1,067,520 of the 48 kHz mix, aligned with frame 556. `Voice.wav` is the isolated voice before mix gain. `Coast.wav` contains the ambience and effects. `Mix.wav` is the limited stereo master. `edit.json` records placements and source intervals.

The delivery folder contains narrated 4K and 1080p MP4s with matching SRT sidecars. Its `website/` subfolder contains the 1280 × 720 web film, JPEG poster, ten English WebVTT cues and a timed transcript. Review and copy those four assets into `website/assets/` together. The full-resolution videos retain the picture packets of the verified exports and use stereo AAC at 256 kb/s. The website film uses a smaller H.264 encode with stereo AAC at 96 kb/s. All three are prepared for progressive playback.

Both commands require fresh output directories. If either is interrupted, preserve the original inputs and use a new destination. Keep the private take, stems, plates, editable scene and full-size masters outside Git. Only the public web delivery goes into the site. No renderer uploads or publishes anything.
