#!/usr/bin/env bash
set -euo pipefail
# Install a .deb in clean Debian and Ubuntu containers and check it there.
# Newer releases rename library packages, which a test on the machine that
# built the package never shows. Usage:
#   scripts/test-deb.sh app.deb [command [argument...]]
#
# The command, for example `app --version`, runs after the installation.
# DEB_TEST_IMAGES replaces the images. Needs Docker.
IMAGES="${DEB_TEST_IMAGES:-debian:13 ubuntu:26.04}"

(($# >= 1)) || { echo "usage: scripts/test-deb.sh app.deb [command...]" >&2; exit 2; }
DEB="$1"
shift

# Runs in the containers, whose images have little more than bash and apt.
# shellcheck disable=SC2016
CHECK='
export DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8
cat > /tmp/app.deb
# Without recommended packages: the hard dependencies have to suffice.
{
  apt-get -o Acquire::Retries=3 -qq update
  apt-get -o Acquire::Retries=3 -qq -y --no-install-recommends install /tmp/app.deb
} >/tmp/install.log 2>&1 || { tail -n 40 /tmp/install.log >&2; exit 1; }

name=$(dpkg-deb -f /tmp/app.deb Package)
mapfile -t files < <(dpkg -L "$name")

# The app finds its own libraries itself; ldd needs to be told.
declare -A directories=()
for file in "${files[@]}"; do
  if [[ -f "$file" && "$file" == *.so* ]]; then directories["${file%/*}"]=1; fi
done
LD_LIBRARY_PATH=$(IFS=:; echo "${!directories[*]}")

missing=0
for file in "${files[@]}"; do
  [[ -f "$file" ]] || continue
  while read -r library arrow state; do
    [[ "$arrow $state" == "=> not found" ]] || continue
    echo "$file needs the missing library $library" >&2
    missing=1
  done < <(LD_LIBRARY_PATH="$LD_LIBRARY_PATH" ldd "$file" 2>/dev/null)
done
((missing == 0)) || exit 1
unset LD_LIBRARY_PATH

if (($#)); then "$@"; fi
dpkg-query -W -f "installed and checked \${Package} \${Version}\n" "$name"
'

# Registries time out now and then: try three times.
download() {
  local attempt
  if docker image inspect "$1" >/dev/null 2>&1; then return; fi
  for attempt in 1 2 3; do
    docker pull --quiet "$1" >/dev/null && return
    echo "could not download $1 (attempt $attempt)" >&2
    sleep $((attempt * 15))
  done
  return 1
}

for image in $IMAGES; do
  echo "== $image: $(basename "$DEB")"
  download "$image"
  docker run --rm -i "$image" bash -euo pipefail -c "$CHECK" bash "$@" < "$DEB"
done
