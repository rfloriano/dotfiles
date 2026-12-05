# Check any file in home that have a config other than your ~/.zshrc
rm -f ~/.profile ~/.bashrc ~/.zprofile

# Install homebrew
./homebrew/install.sh 2>&1

# Put a freshly installed brew on PATH for the rest of this script
if [ -x /opt/homebrew/bin/brew ]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
elif [ -x /usr/local/bin/brew ]; then
  eval "$(/usr/local/bin/brew shellenv)"
fi

# Run Homebrew through the Brewfile and run install.sh in subfolders
./installall.sh

# Move symlinks files from subfolders
./dotfiles.sh

echo '  All installed!'