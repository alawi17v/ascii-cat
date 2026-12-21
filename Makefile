# ASCII Cat: a macOS screen saver. Structure and build follow ascii-reef (MIT, see LICENSE).
NAME      := AsciiCat
SAVER     := build/$(NAME).saver
MIN_OS    := 13.0
ARCHS     := arm64 x86_64
SWIFTC    := xcrun swiftc
OPT       := -O -wmo -enforce-exclusivity=unchecked
SWIFTFLAGS := $(OPT) -swift-version 5 -parse-as-library -module-name $(NAME)

COMMON    := $(wildcard common/Engine/*.swift common/Kit/*.swift common/Creatures/*.swift)
CORE      := $(COMMON) macos/Sources/Renderer.swift
SOURCES   := $(COMMON) $(wildcard macos/Sources/*.swift)
INSTALL_DIR := $(HOME)/Library/Screen Savers
SIGN_ID   ?= -
# extra codesign flags; releases add --options runtime --timestamp for notarization
SIGN_FLAGS ?=

.PHONY: all saver install uninstall run stage check frame thumbnail demo zip release clean

all: saver

saver: $(SAVER)

build/%/$(NAME): $(SOURCES)
	@mkdir -p $(dir $@)
	$(SWIFTC) $(SWIFTFLAGS) -target $*-apple-macos$(MIN_OS) \
		-emit-library -Xlinker -bundle -o $@ $(SOURCES)

$(SAVER): $(foreach a,$(ARCHS),build/$(a)/$(NAME)) macos/Resources/Info.plist
	rm -rf $@
	mkdir -p $@/Contents/MacOS $@/Contents/Resources
	lipo -create $(foreach a,$(ARCHS),build/$(a)/$(NAME)) -output $@/Contents/MacOS/$(NAME)
	cp macos/Resources/Info.plist $@/Contents/Info.plist
	@if [ -f macos/Resources/thumbnail.png ]; then cp macos/Resources/thumbnail*.png $@/Contents/Resources/; fi
	codesign --force $(SIGN_FLAGS) --sign "$(SIGN_ID)" $@
	@echo "built $@"

install: $(SAVER)
	mkdir -p "$(INSTALL_DIR)"
	rm -rf "$(INSTALL_DIR)/$(NAME).saver"
	cp -R $(SAVER) "$(INSTALL_DIR)/"
	@# the hosts hold on to the old code until they are restarted
	-killall legacyScreenSaver WallpaperAgent 2>/dev/null; true
	@echo "installed to $(INSTALL_DIR)/$(NAME).saver"
	@echo "choose it in System Settings > Wallpaper > Screen Saver (under Other)"

uninstall:
	rm -rf "$(INSTALL_DIR)/$(NAME).saver"

# loads the bundle like the system does, in a window
build/cat-host: macos/Tools/host/main.swift
	@mkdir -p build
	$(SWIFTC) -O -swift-version 5 macos/Tools/host/main.swift -o $@

run: $(SAVER) build/cat-host
	build/cat-host $(SAVER)

# what "Options…" opens
stage: $(SAVER) build/cat-host
	build/cat-host $(SAVER) --options

build/check: $(COMMON) $(wildcard common/Check/*.swift)
	@mkdir -p build
	$(SWIFTC) -O -swift-version 5 -module-name CatCheck $(COMMON) $(wildcard common/Check/*.swift) -o $@

# the engine's own checks, then the bundle loaded and 30 frames drawn without showing anything
check: build/check $(SAVER) build/cat-host
	build/check
	build/cat-host $(SAVER) --preview --frames 30
	build/cat-host $(SAVER) --mute --frames 30

build/cat-render: $(CORE) macos/Tools/render/main.swift
	@mkdir -p build
	$(SWIFTC) $(OPT) -swift-version 5 -module-name CatRender $(CORE) macos/Tools/render/main.swift -o $@

frame: build/cat-render
	build/cat-render --size 1512x982 --scale 2 --times 14.5 --out build/frame.png

thumbnail: build/cat-render
	build/cat-render --size 720x450 --scale 1 --times 8 --visit-at 0.5 --seed 3 --no-hud --out build/thumb.png
	sips -z 180 288 build/thumb.png --out macos/Resources/thumbnail.png >/dev/null
	sips -z 360 576 build/thumb.png --out macos/Resources/thumbnail@2x.png >/dev/null

zip: $(SAVER)
	cd build && rm -f $(NAME).saver.zip && ditto -c -k --keepParent $(NAME).saver $(NAME).saver.zip

# a clean build, checked and zipped, with the cask's version and sha256 set to match
CASK     := packaging/homebrew/Casks/ascii-cat.rb
VERSION   = $(shell /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' macos/Resources/Info.plist)

release: clean
	$(MAKE) check zip
	@sha=$$(shasum -a 256 build/$(NAME).saver.zip | cut -d' ' -f1); \
	perl -pi -e 's/^(\s*version ")[^"]*"/$${1}$(VERSION)"/; s/^(\s*sha256 ")[^"]*"/$${1}'"$$sha"'"/' $(CASK); \
	echo "v$(VERSION)  build/$(NAME).saver.zip  sha256 $$sha"; \
	echo "updated $(CASK)"

clean:
	rm -rf build

demo: build/cat-render
	build/cat-render --size 800x500 --scale 2 --seed 1 --energy 0.9 --no-hud --video 1,17,15 \
	  | ffmpeg -loglevel error -y -f rawvideo -pix_fmt bgra -s 1600x1000 -r 15 -i - \
	    -vf "scale=800:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" \
	    docs/demo.gif
