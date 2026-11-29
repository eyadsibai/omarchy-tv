#!/usr/bin/env bash
# packaging/aur/release.sh — publish the omarchy-tv AUR package for a tagged release.
#
#   packaging/aur/release.sh 0.2.0            update ./aur-omarchy-tv (a clone of the AUR repo),
#                                              then commit and push it
#   packaging/aur/release.sh 0.2.0 --dry-run  the same without the push
#
# Needs: the tag vX.Y.Z pushed to GitHub, makepkg, and an AUR account whose SSH key
# can push to ssh://aur@aur.archlinux.org/omarchy-tv.git.
set -euo pipefail

version="${1:?usage: release.sh <version> [--dry-run]}"
dry_run="${2:-}"
here="$(cd "$(dirname "$0")" && pwd)"
work="${AUR_DIR:-$here/../../aur-omarchy-tv}"
url="https://github.com/eyadsibai/omarchy-tv/archive/refs/tags/v$version.tar.gz"

if [ ! -d "$work/.git" ]; then
  git clone ssh://aur@aur.archlinux.org/omarchy-tv.git "$work"
fi

sum="$(curl -fsSL "$url" | sha256sum | cut -d' ' -f1)"
sed -e "s/^pkgver=.*/pkgver=$version/" -e "s/^pkgrel=.*/pkgrel=1/" \
    -e "s/^sha256sums=.*/sha256sums=('$sum')/" "$here/PKGBUILD" > "$work/PKGBUILD"
cp "$here/omarchy-tv.install" "$work/"
(cd "$work" && makepkg --printsrcinfo > .SRCINFO)

cd "$work"
git add PKGBUILD .SRCINFO omarchy-tv.install
if ! git diff --cached --quiet; then
  git commit -m "Update to $version"
fi
# Push whatever the AUR doesn't have yet: this commit, or one left by an earlier
# --dry-run or failed push. A new AUR package has no master branch yet.
git fetch -q origin 2>/dev/null || true
if git rev-parse -q --verify origin/master >/dev/null && [ -z "$(git log origin/master..HEAD --oneline)" ]; then
  echo "AUR package already at $version"; exit 0
fi
if [ "$dry_run" = --dry-run ]; then
  echo "Committed in $work; not pushed (--dry-run)"
else
  git push origin HEAD:master
  echo "Published omarchy-tv $version to the AUR"
fi
