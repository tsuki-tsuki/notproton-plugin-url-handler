# URL Manager icon

`AppIcon.icon` is the native Icon Composer document. Its opaque, full-bleed
`Assets/Artwork.png` lets macOS apply one squircle mask, without a second inset
tile. `scripts/build-icon.py` compiles Assets.car and a compatibility ICNS with
Apple's asset compiler. Both are bundled, with CFBundleIconName set to AppIcon.
Building requires Xcode 26 or newer; the app still targets macOS 14 and newer.

The artwork was created with the built-in image generation tool. Selected prompt:

> Edit this into FULL-BLEED SQUARE SOURCE ART for Apple's native icon compiler. Keep the two silver interlocking chain links exactly as the central subject, with the same proportions and shading. Replace the rounded charcoal tile plus transparent outer margin with ONE completely opaque charcoal gradient that fills the entire square canvas edge to edge. Remove the tile's boundary, rounded corners, outer rim, bevel, drop shadow, and all transparent space: there must be NO inner tile outline, no rounded rectangle drawn within the image, and no border. All four canvas corners must be opaque charcoal. The entire background is one seamless graphite field. Keep a generous gap between the chain and canvas edges. No orbit, no text, no extra symbols. Native macOS will apply the final squircle mask; do not draw a squircle yourself.
