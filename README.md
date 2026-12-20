![The cat playing with the yarn](docs/demo.gif)

# ASCII Cat

![License: MIT](https://img.shields.io/badge/License-MIT-yellow)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-blue)

A macOS screen saver: a cat plays with a ball of yarn in a cozy room at night, drawn entirely in ASCII text characters. The cat, the yarn and the room are simulated on every frame and drawn into a grid of character cells, which Metal puts on screen. Every so often the cat walks right up to you, sits, looks at you for a few seconds with a slow blink or two, and goes back to its yarn.

## What the cat does

Watches the yarn, wanders, stalks, pounces, bats the ball, chases it, wrestles
with it, gets tangled in the strand, grooms, stretches, rests in a loaf, and
visits you. How often it plays depends on its energy, which runs down with play
and comes back with rest.

![The cat visiting](docs/visit.png)

## Install

Requires macOS 13 or later and runs on Apple Silicon and Intel.

### Homebrew

```bash
brew install --cask alawi17v/ascii-cat/ascii-cat
```

A later version comes with `brew upgrade --cask ascii-cat`. To remove it, run
`brew uninstall --cask ascii-cat`, and add `--zap` to forget the saved options too.

### Download

Download `AsciiCat.saver.zip` from the
[latest release](https://github.com/alawi17v/ascii-cat/releases/latest), unzip it,
and double-click `AsciiCat.saver`. macOS asks whether to install it for you or for
all users. Then see [If macOS won't open it](#if-macos-wont-open-it).

### From Source

You need Xcode Command Line Tools (`xcode-select --install`)

```bash
git clone https://github.com/alawi17v/ascii-cat.git
cd ascii-cat
make install
```

This builds a universal `AsciiCat.saver`, copies it to `~/Library/Screen Savers`
and restarts the screen saver host. `make run` opens the saver in a window if you
want a look before installing, and `make uninstall` removes it.

### If macOS won't open it

A release that isn't notarized by Apple can be blocked. A copy that came from
the internet, through Homebrew or the download above, is marked as quarantined,
and if it isn't notarized macOS may
say it can't check the saver for malicious software, show an error in its place,
or leave the screen blank. Building from source avoids this.

To clear the mark on your copy and restart the screen saver host, run:

```bash
xattr -dr com.apple.quarantine ~/Library/Screen\ Savers/AsciiCat.saver
killall legacyScreenSaver WallpaperAgent
```

If you installed it for all users, the saver is in `/Library/Screen Savers`
instead, and the `xattr` command needs `sudo`.

Only do this for a copy you got from this repository's releases or its Homebrew
tap. The code is all here if you'd rather read it or build it yourself.

## Turn it on

On macOS 14 and later the screen saver lives inside the wallpaper settings.

1. Open **System Settings → Wallpaper** and select **Screen Saver…** under the wallpaper preview.
2. Next to **Use Screen Saver** choose **Custom**.
3. Scroll the list all the way down to **Other**. ASCII Cat is usually the last one there. Select it, then **Done**.

On macOS 13 it is **System Settings → Screen Saver**, then **Other** at the bottom of the list.

To see it right away without waiting:

```bash
open -a ScreenSaverEngine
```

## Options

With ASCII Cat chosen (see [Turn it on](#turn-it-on)), select **Options…**.

A window opens with the scene running beside the options. Changes show at once
and are saved as you make them. The window can be resized and zoomed.

| Option               | What it does                                                      |
| -------------------- | ----------------------------------------------------------------- |
| Coat                 | Orange tabby, grey tabby, black, white, tuxedo, calico, or random |
| Cat size             | Smaller or bigger cat, −50% to +100%                              |
| Energy               | Lazy, easy or playful                                             |
| Visits to you        | Never, rarely, sometimes or often; **Now** calls the cat over     |
| Yarn                 | Red, blue, green, yellow, purple or random                        |
| Rug on the floor     | Show the braided rug                                              |
| Character size       | Smaller cells for more detail, bigger for a chunkier look         |
| Frame rate           | 30 or 60 fps                                                      |
| Show the status line | Characters drawn and frame rate in the corner                     |

## Credits

See [LICENSE](LICENSE).

For how the code is laid out and how to work on it, see
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).
