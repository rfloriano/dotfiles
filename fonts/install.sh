#!/bin/sh
#
# Powerline fonts (the zsh theme uses their symbols).

if [ ! -d "/tmp/powerline-fonts" ]; then
  cd /tmp/ && git clone https://github.com/powerline/fonts.git powerline-fonts
  cd /tmp/powerline-fonts/ && ./install.sh
fi