#!/bin/sh

# sed -i "s/$(grep -oP 'version=\K[^ ]+' module.prop)/$(cat module.prop | grep 'version=' | awk -F '=' '{print $2}')($(git log --oneline -n 1 | awk '{print $1}'))/g" module.prop
# Optional $1: explicit output zip name (per-arch offline builds, see offline/).
OUT=${1:-box_for_root-$(cat module.prop | grep 'version=' | awk -F '=' '{print $2}').zip}
zip -r -o -X -ll "$OUT" ./ -x '.git/*' -x 'CHANGELOG.md' -x 'update.json' -x 'build.sh' -x '.github/*' -x 'docs/*' -x 'offline/*' -x 'AGENTS.md' -x '.gitignore' -x 'box_for_root-*.zip'
