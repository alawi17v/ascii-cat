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

The cask lives in `packaging/homebrew/Casks/ascii-cat.rb`. Releases are made by
the Release workflow when a `v<version>` tag is pushed: it signs with a
Developer ID, notarizes, publishes the zip and updates the tap repository
`alawi17v/homebrew-ascii-cat`. See [RELEASING.md](RELEASING.md) for the steps
and the secrets it needs.

To do it by hand instead:

1. Raise the version in `macos/Resources/Info.plist` and in the cask.
2. `make SIGN_ID="Developer ID Application: …" SIGN_FLAGS="--options runtime --timestamp"`.
3. Zip the saver, `xcrun notarytool submit` the zip, then `xcrun stapler staple` the saver.
4. `make zip`, then attach `build/AsciiCat.saver.zip` to a GitHub release tagged `v<version>`.
5. Put `shasum -a 256 build/AsciiCat.saver.zip` into the cask's `sha256`.
6. Copy the cask to `Casks/ascii-cat.rb` in the tap repository.

Without a Developer ID, `make release` makes an ad-hoc signed release: a clean
build, `make check`, the zip, and the cask's version and sha256 set to match.
Upload the very zip it measured, since a rebuilt zip has a different sha256 and
`brew install` then fails with a checksum mismatch. People who install that
release need the quarantine steps in the README.

An ad-hoc signed saver (plain `make`) is fine for your own Mac, but a copy
downloaded through Homebrew is quarantined, and macOS will refuse to load it
unless it is signed with a Developer ID and notarized.
