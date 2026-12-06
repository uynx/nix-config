# usage: _install-extensions.sh ROOT ID VERSION SRC [ID VERSION SRC]...
# Chromium writes indexed rulesets into an extension's folder, so each one runs from a writable copy.
set -eu
root=$1
shift
while [ $# -gt 0 ]; do
  dir=$root/$1/$2
  if [ ! -f "$dir/manifest.json" ]; then
    test -f "$3/manifest.json"
    rm -rf "${root:?}/$1"
    mkdir -p "$root/$1"
    cp -rT --no-preserve=mode "$3" "$dir.tmp"
    mv "$dir.tmp" "$dir"
  fi
  shift 3
done
