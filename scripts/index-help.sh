#!/bin/zsh
# Rebuilds the Help Book's search indexes. Run after changing any help page, and commit the result.
set -euo pipefail

cd "${0:A:h}/../DashcamStitcher/DashcamStitcher.help/Contents/Resources/en.lproj"
hiutil -I corespotlight -C -a -s en -l en -f search.cshelpindex .
hiutil -I lsm -C -a -s en -l en -f search.helpindex .
