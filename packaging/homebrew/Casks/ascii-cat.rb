# Homebrew cask for ASCII Cat. It belongs in the tap repository
# github.com/alawi17v/homebrew-ascii-cat (as Casks/ascii-cat.rb), so that
#   brew install --cask alawi17v/ascii-cat/ascii-cat
# finds it. Update version and sha256 for each release (shasum -a 256 AsciiCat.saver.zip).
cask "ascii-cat" do
  version "0.1.0"
  sha256 "f43139d95f46cec26a34d59c02a6b35e48ce07db96fd893bab59b1793e4c0ebf"

  url "https://github.com/alawi17v/ascii-cat/releases/download/v#{version}/AsciiCat.saver.zip"
  name "ASCII Cat"
  desc "Screen saver of an ASCII cat playing with a ball of yarn"
  homepage "https://github.com/alawi17v/ascii-cat"

  depends_on macos: ">= :ventura"

  screen_saver "AsciiCat.saver"

  postflight do
    system_command "/usr/bin/killall", args: ["legacyScreenSaver", "WallpaperAgent"], must_succeed: false
  end

  zap trash: "~/Library/Containers/com.apple.ScreenSaver.Engine.legacyScreenSaver/Data/Library/Application Support/com.alawi17v.AsciiCat"
end
