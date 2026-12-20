# Development

Plain Swift built by a Makefile with `xcrun swiftc`. There is no Xcode project.

## Layout

```
common/
  Engine/     Core maths and camera, CellBuffer rasterizer, Mesh helpers,
              Room (floor, rug, wall, window), CatScene (the frame loop)
  Creatures/  Cat (rig, poses, gait, drawing), CatBrain (behaviour),
              Yarn (rolling ball and verlet strand)
  Kit/        Compose, Layout, Raster (from ascii-reef), Options (preferences)
  Check/      build/check: headless simulation and settings checks
macos/
  Sources/    AsciiCatView (ScreenSaverView), Renderer and Canvas (Metal),
              Settings (plist store), Stage (the Options window)
  Tools/      render (cat-render, PNG frames) and host (cat-host, runs the
              saver outside System Settings)
  Resources/  Info.plist and thumbnails
```

Files adapted from ascii-reef keep a credit line at the top.

## How a frame is made

1. `CatScene.advance` steps the brain, the cat and the yarn in 1/120 s substeps.
2. `Room.fill` casts a ray through every cell onto the floor or wall plane.
3. The yarn and the cat are drawn as triangles, tubes and threads into the
   `CellBuffer`, with depth, so each cell keeps the nearest surface.
4. `resolve` turns each cell's material, light and normal into a glyph and a
   colour. A rim pass picks edge glyphs.
5. The grid is packed and handed to Metal, which draws each glyph from an atlas
   over a soft backdrop and glow.

## Make targets

| Target                       | What it does                                              |
| ---------------------------- | --------------------------------------------------------- |
| `make`                       | Builds `build/AsciiCat.saver` (universal, ad-hoc signed)  |
| `make install` / `uninstall` | Copies to or removes from `~/Library/Screen Savers`       |
| `make check`                 | Headless checks, then the saver in the host for 30 frames |
| `make stage`                 | Opens the Options window in the host                      |
| `make run`                   | Runs the saver full screen in the host                    |
| `make frame`                 | Renders a PNG with `cat-render`                           |
| `make thumbnail`             | Remakes the System Settings thumbnails                    |
| `make demo`                  | Remakes `docs/demo.gif` (needs ffmpeg)                    |
| `make zip`                   | Zips the saver for a release                              |
| `make release`               | Clean build, checks, zip, and the cask's version and sha256 |

## Useful renders

```bash
build/cat-render --size 1600x1000 --times 4,8,12 --seed 1 --debug --out build/f.png
```

```bash
build/cat-render --times 8 --visit-at 0.5 --coat tuxedo --out build/v.png
```

`--debug` prints what the cat is doing each second. `--visit-at` starts a visit
at that time. Other options: `--coat`, `--cat-size`, `--yarn`, `--energy`,
`--visits`, `--no-rug`, `--char-size`, `--no-hud`, `--cpu`, `--text`, `--video`.

## Settings

Preferences live in a plist in the screen saver's sandbox container,
`~/Library/Containers/com.apple.ScreenSaver.Engine.legacyScreenSaver/Data/Library/Application Support/com.alawi17v.AsciiCat/settings.plist`
when run by macOS, or under `~/Library/Application Support` when run by the
host. The saver re-reads the file when it changes, so the Options window and a
running saver stay in step.

## Releasing

The cask lives in `packaging/homebrew/Casks/ascii-cat.rb`. For a release:

1. Raise `CFBundleShortVersionString` (and `CFBundleVersion`) in `macos/Resources/Info.plist`.
2. `make release`. It builds from clean, runs `make check`, zips the saver to
   `build/AsciiCat.saver.zip`, and writes the version and the zip's sha256 into the cask.
3. Commit the Info.plist and cask changes, tag the commit `v<version>` and push the tag.
4. Create a GitHub release from that tag and attach `build/AsciiCat.saver.zip`.
   The name must stay `AsciiCat.saver.zip`, since the cask's URL points at it.
5. Copy the cask to `Casks/ascii-cat.rb` in the tap repository `alawi17v/homebrew-ascii-cat`.
6. Check it: `brew install --cask alawi17v/ascii-cat/ascii-cat` on a Mac, and see
   that the saver shows up and runs.

Upload the very zip that `make release` measured. A rebuilt zip has a different
sha256, and `brew install` then fails with a checksum mismatch.

The saver is only ad-hoc signed today. A copy downloaded through Homebrew is
quarantined, and macOS will refuse to load it until it is signed with a
Developer ID and notarized (`make SIGN_ID="Developer ID Application: …"`, then
`xcrun notarytool submit` on the zip and `xcrun stapler staple` on the saver).
