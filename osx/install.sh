#!/bin/sh
#
# macOS settings. Needs sudo for the names and the login window; bootstrap.sh
# asks for the password once beforehand. Some settings apply after a restart.

# Login shell: zsh (macOS's default; chsh asks for a password, so only if needed)
[ "$(dscl . -read ~ UserShell | awk '{print $2}')" = /bin/zsh ] || chsh -s /bin/zsh

# Computer name: Finder/AirDrop name, Bonjour name and network hostname
sudo scutil --set ComputerName rfloriano-mac
sudo scutil --set LocalHostName rfloriano-mac
sudo scutil --set HostName rfloriano-mac

# Enabled key repeat.
defaults write -g ApplePressAndHoldEnabled -bool false

# Show the ~/Library folder.
chflags nohidden ~/Library

# Safari keeps its settings in a protected container: the Safari lines below only
# work if the terminal running this script has Full Disk Access (System Settings ›
# Privacy & Security). Quit Safari first.

# Hide Safari's bookmark bar.
defaults write com.apple.Safari ShowFavoritesBar -bool false

# Set up Safari for development.
defaults write com.apple.Safari IncludeInternalDebugMenu -bool true
defaults write com.apple.Safari IncludeDevelopMenu -bool true
defaults write com.apple.Safari.SandboxBroker ShowDevelopMenu -bool true
defaults write com.apple.Safari WebKitDeveloperExtrasEnabledPreferenceKey -bool true
defaults write com.apple.Safari "com.apple.Safari.ContentPageGroupIdentifier.WebKit2DeveloperExtrasEnabled" -bool true
defaults write NSGlobalDomain WebKitDeveloperExtras -bool true

# Disable the “Are you sure you want to open this application?” dialog
defaults write com.apple.LaunchServices LSQuarantine -bool false

# Reveal IP address, hostname, OS version, etc. when clicking the clock
# in the login window
sudo defaults write /Library/Preferences/com.apple.loginwindow AdminHostInfo HostName

# Disable smart dashes as they’re annoying when typing code
defaults write NSGlobalDomain NSAutomaticDashSubstitutionEnabled -bool false

# Finder: show all filename extensions
defaults write NSGlobalDomain AppleShowAllExtensions -bool true

# Finder: show path bar
defaults write com.apple.finder ShowPathbar -bool true

# When performing a search, search the current folder by default
defaults write com.apple.finder FXDefaultSearchScope -string "SCcf"

# Disable the warning when changing a file extension
defaults write com.apple.finder FXEnableExtensionChangeWarning -bool false

# Avoid creating .DS_Store files on network volumes
defaults write com.apple.desktopservices DSDontWriteNetworkStores -bool true

# Speed up Mission Control animations
defaults write com.apple.dock expose-animation-duration -float 0.1

# Only use UTF-8 in Terminal.app
defaults write com.apple.terminal StringEncodings -array 4

# Don’t display the annoying prompt when quitting iTerm
defaults write com.googlecode.iterm2 PromptOnQuit -bool false

# Scroll events as up/down keys when the terminal is in the "alternate screen" mode used by programs like less, vim, emacs, etc.
defaults write com.googlecode.iterm2 AlternateMouseScroll -bool true

# Enable the WebKit Developer Tools in the Mac App Store
defaults write com.apple.appstore WebKitDeveloperExtras -bool true

# Enable Debug Menu in the Mac App Store
defaults write com.apple.appstore ShowDebugMenu -bool true

# Disable “natural” (Lion-style) scrolling
defaults write NSGlobalDomain com.apple.swipescrolldirection -bool false

# Short keyboard repeat
defaults write -g InitialKeyRepeat -int 10 # normal minimum is 15 (225 ms)
defaults write -g KeyRepeat -int 1 # normal minimum is 2 (30 ms)

# Dock: auto-hide, on the left, magnify on hover
defaults write com.apple.dock autohide -bool true
defaults write com.apple.dock orientation -string left
defaults write com.apple.dock magnification -bool true
defaults write com.apple.dock largesize -int 58

# Hot corner: bottom right opens Quick Note
defaults write com.apple.dock wvous-br-corner -int 14
defaults write com.apple.dock wvous-br-modifier -int 0

# Trackpad: tap to click
defaults write com.apple.AppleMultitouchTrackpad Clicking -bool true
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad Clicking -bool true
defaults write -g com.apple.mouse.tapBehavior -int 1
defaults -currentHost write -g com.apple.mouse.tapBehavior -int 1

# Trackpad: Force Click off, no two-finger swipe between pages,
# Control + scroll zooms the screen (Accessibility zoom)
defaults write -g com.apple.trackpad.forceClick -bool false
defaults write -g AppleEnableSwipeNavigateWithScrolls -bool false
defaults write com.apple.AppleMultitouchTrackpad HIDScrollZoomModifierMask -int 262144
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad HIDScrollZoomModifierMask -int 262144

# Pointer speeds: trackpad, mouse tracking, mouse scrolling, double-click
defaults write -g com.apple.trackpad.scaling -float 1
defaults write -g com.apple.mouse.scaling -float 1.5
defaults write -g com.apple.scrollwheel.scaling -float 0.5
defaults write -g com.apple.mouse.doubleClickThreshold -float 0.5

# Screenshots go to ~/Desktop/Screenshots (the Desktop syncs through iCloud)
mkdir -p "$HOME/Desktop/Screenshots"
defaults write com.apple.screencapture location -string "$HOME/Desktop/Screenshots"
killall SystemUIServer 2>/dev/null

# Dark mode
defaults write -g AppleInterfaceStyle -string Dark

killall Dock
