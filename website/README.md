# LidPilot website

Static GitHub Pages content for [lidpilot.app](https://lidpilot.app/). The
coastline is a local SVG with light and dark palettes. CSS and a first-party
script provide the mode preview, keyboard navigation and copy control. The
download, default preview, setup and recovery instructions, film, captions and
transcript work without JavaScript. No third-party fonts, analytics, cookies,
WebGL or frontend runtime dependencies are required.

Both download links, release notes, checksums and Homebrew command refer to
the public stable release. The Pages validator checks the `hero` and `install`
download URLs and the `notes` tag URL using their `data-release-link` markers.
Keep the visible version, README and tap in sync at publication. Record
evidence for local candidates in [verification](../docs/VERIFICATION.md).

Native product images are exported from the actual SwiftUI/AppKit views through
the Debug-only isolated capture harness. Supported session states are staged
with simulated power controls. Product captures omit the QA banner, while
interactive QA previews retain it. Report hardware observations separately.

The 27-second [One last build](../media/one-last-build/DIRECTOR.md) film uses a
still poster until the visitor starts playback. The full poster is a Play
button while script is available. Activation passes control to the native
player, including after a rejected play request so the visitor can retry.
Without script, native controls are present immediately. The video asks
for no preload, plays inline, offers English WebVTT captions and pauses
when the document becomes hidden. The transcript includes the relevant
visual states. Keep the poster, movie, captions and timed text in sync.
Full-size masters stay outside Git.

`CNAME` declares `lidpilot.app`. Stable metadata uses
`https://lidpilot.app/updates/appcast.xml`. The retained signed RC feed remains
at `/rc/appcast.xml` and its signed bytes must not be edited during migration.
Validate with `ruby scripts/validate_pages_site.rb --self-test` before the manual
Pages workflow. That workflow publishes `website/` unchanged and does not create
a stable app release.

Preview on this Mac with `python3 -m http.server 8766 --bind 127.0.0.1 --directory website`.

For the overlapping sessions example, check a 320 CSS px viewport with the
browser's default font at 24 px in light and dark. All five timestamps must
remain readable and clear of the paragraph below them. The 9:15 and 9:45
labels sit on the second row. At the usual 16 px setting they share one row
with the other three timestamps. Change modes by keyboard and verify the
selected image and description stay together.

## Homebrew

The `#homebrew-install` section offers the
[project tap](https://github.com/Marios1111/homebrew-tap). Keep
the cleanup instructions consistent with [Homebrew distribution](../docs/HOMEBREW.md).
The button writes only the displayed command to the clipboard on click,
announces success or failure, and leaves the text selectable without JavaScript.
