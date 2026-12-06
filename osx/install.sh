#!/bin/sh
#
# macOS settings. Needs sudo for the names and the login window; bootstrap.sh
# asks for the password once beforehand. Some settings apply after a restart.
#
# Most preferences live in osx/settings/, a snapshot of the real Mac's values
# (Dock, Finder, trackpad, keyboard, menu bar, screenshots...). Refresh it after
# changing settings in System Settings:
#   /usr/bin/python3 -I migrate/settings.py snapshot migrate/settings.txt osx/settings
# The lines below are what the snapshot doesn't hold.

cd "$(dirname "$0")/.." || exit 1

# Login shell: zsh (macOS's default; chsh asks for a password, so only if needed)
[ "$(dscl . -read ~ UserShell | awk '{print $2}')" = /bin/zsh ] || chsh -s /bin/zsh

# Computer name: Finder/AirDrop name, Bonjour name and network hostname
sudo scutil --set ComputerName rfloriano-mac
sudo scutil --set LocalHostName rfloriano-mac
sudo scutil --set HostName rfloriano-mac

# Reveal IP address, hostname, OS version, etc. when clicking the clock
# in the login window
sudo defaults write /Library/Preferences/com.apple.loginwindow AdminHostInfo HostName

# Show the ~/Library folder.
chflags nohidden ~/Library

# The snapshot: merged key by key into the current settings.
mkdir -p "$HOME/Desktop/Screenshots"
/usr/bin/python3 -I migrate/settings.py apply osx/settings

# Safari keeps its settings in a protected container: these only work if the
# terminal running this script has Full Disk Access (System Settings ›
# Privacy & Security). Quit Safari first.
defaults write com.apple.Safari ShowFavoritesBar -bool false
defaults write com.apple.Safari IncludeInternalDebugMenu -bool true
defaults write com.apple.Safari IncludeDevelopMenu -bool true
defaults write com.apple.Safari.SandboxBroker ShowDevelopMenu -bool true
defaults write com.apple.Safari WebKitDeveloperExtrasEnabledPreferenceKey -bool true
defaults write com.apple.Safari "com.apple.Safari.ContentPageGroupIdentifier.WebKit2DeveloperExtrasEnabled" -bool true
defaults write NSGlobalDomain WebKitDeveloperExtras -bool true

# Disable the “Are you sure you want to open this application?” dialog
defaults write com.apple.LaunchServices LSQuarantine -bool false

# Avoid creating .DS_Store files on network volumes
defaults write com.apple.desktopservices DSDontWriteNetworkStores -bool true

# Speed up Mission Control animations
defaults write com.apple.dock expose-animation-duration -float 0.1

# Only use UTF-8 in Terminal.app
defaults write com.apple.terminal StringEncodings -array 4

# iTerm2: no prompt when quitting; scroll as up/down keys in full-screen apps (less, vim)
defaults write com.googlecode.iterm2 PromptOnQuit -bool false
defaults write com.googlecode.iterm2 AlternateMouseScroll -bool true

# Mac App Store: WebKit developer tools and the debug menu
defaults write com.apple.appstore WebKitDeveloperExtras -bool true
defaults write com.apple.appstore ShowDebugMenu -bool true

killall Dock Finder SystemUIServer 2>/dev/null
