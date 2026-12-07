# Signalbox identity

Approved by Greg on 2026-12-06: a routed S with two circular signal terminals, using
hazard yellow and near-black. The original PNG artwork was created with the built-in
image-generation tool.

| Variant | Artwork |
| --- | --- |
| Light | [Black mark on yellow](signalbox-light.png) |
| Dark | [Yellow mark on near-black](signalbox-dark.png) |

The README chooses the matching image with a `prefers-color-scheme` picture source,
with the light image as its fallback. The square source images are 1254 × 1254 pixels;
the intended palette is yellow `#FFD400` and near-black `#111315`.

The canonical approved masters live in [Signalbox Core](https://github.com/Pipe-Nightmare/signalbox-core/tree/master/docs/brand).
Each repository keeps an identical local copy so its README renders independently.
Preserve the approved geometry when preparing platform-specific icon assets.

## App icon
`Resources/Assets.xcassets/AppIcon.appiconset` is the light master scaled into the macOS
icon shape (824 px rounded square centred on a 1024 px transparent canvas). The artwork
itself is unchanged.
