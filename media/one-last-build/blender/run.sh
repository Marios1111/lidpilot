#!/bin/zsh
set -eu
cd -- "${0:A:h}"
exec /usr/bin/nice -n 15 /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup -t 2 -noaudio --python-exit-code 1 -P "$PWD/notebook.py" -- "$@"
