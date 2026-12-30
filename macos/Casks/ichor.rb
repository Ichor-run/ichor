# Template. scripts/bundle-dmg.sh fills in the version and sha256 and writes build/ichor.rb.
cask "ichor" do
  version "0.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/Ichor-run/ichor/releases/download/v#{version}/Ichor.dmg"
  name "Ichor"
  desc "Self-hosted Git forge and CI that runs on your Mac"
  homepage "https://ichor.run/"

  depends_on arch: :arm64
  depends_on macos: ">= :sonoma"

  app "Ichor.app"

  uninstall quit: "run.ichor.app"

  # Repositories live in ~/Library/Application Support/Ichor, so zap leaves that folder alone.
  zap trash: [
    "~/.ichor/bin/ichor",
    "~/Library/Caches/run.ichor.app",
    "~/Library/HTTPStorages/run.ichor.app",
    "~/Library/Preferences/run.ichor.app.plist",
    "~/Library/WebKit/run.ichor.app",
  ]
end
