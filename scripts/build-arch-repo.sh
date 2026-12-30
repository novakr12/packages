#!/usr/bin/env bash
set -euo pipefail

# Build signed Arch Linux packages (.pkg.tar.zst) and a pacman repository from
# prebuilt Linux release tarballs (*-x86_64-linux.tar.gz), falling back to
# *_amd64.deb packages when a release does not ship a Linux tarball (such as
# soundscape-native).
# Intended to run inside an archlinux:base-devel container.
#
# Usage: bash scripts/build-arch-repo.sh <tarballs-dir> <out-dir> [debs-dir]

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  echo "Usage: $0 <tarballs-dir> <out-dir> [debs-dir]" >&2
  exit 2
fi

tarballs_dir="$(cd "$1" && pwd)"
out_dir="$2"
debs_dir="${3:-}"
if [ -n "$debs_dir" ]; then
  debs_dir="$(cd "$debs_dir" && pwd)"
fi
mkdir -p "$out_dir"
out_dir="$(cd "$out_dir" && pwd)"

: "${PKG_GPG_PRIVATE_KEY:?PKG_GPG_PRIVATE_KEY is required}"
PKG_GPG_PASSPHRASE="${PKG_GPG_PASSPHRASE:-}"

export GNUPGHOME="$(mktemp -d)"
chmod 700 "$GNUPGHOME"
trap 'rm -rf "$GNUPGHOME"' EXIT

printf '%s\n' "$PKG_GPG_PRIVATE_KEY" | gpg --batch --import
key_id="$(gpg --list-secret-keys --with-colons | awk -F: '$1 == "fpr" { print $10; exit }')"
[ -n "$key_id" ] || { echo "Failed to read GPG key fingerprint" >&2; exit 1; }

gpg_sign() {
  local target="$1"
  local args=(--batch --yes --pinentry-mode loopback --detach-sign --use-agent -u "$key_id")
  if [ -n "$PKG_GPG_PASSPHRASE" ]; then
    args+=(--passphrase "$PKG_GPG_PASSPHRASE")
  fi
  gpg "${args[@]}" "$target"
}

# Create a non-root builder user because makepkg refuses to run as root.
if ! id -u builder >/dev/null 2>&1; then
  useradd -m builder
fi

pkg_meta() {
  local name="$1"
  case "$name" in
    fletch)
      PKG_DESC="Fast command palette, app launcher, clipboard hub, and script runner"
      PKG_URL="https://github.com/novakr12/fletch"
      PKG_DEPENDS="('glibc' 'gcc-libs' 'libx11' 'libxcursor' 'libxi' 'libxkbcommon' 'libxkbcommon-x11' 'wayland' 'hicolor-icon-theme')"
      PKG_OPTDEPENDS="('wl-clipboard: Wayland clipboard integration' 'xdg-utils: open files and URLs' 'curl: check for updates')"
      ;;
    reticle)
      PKG_DESC="Fast screenshot, annotation, OCR, and pinned preview tool"
      PKG_URL="https://github.com/novakr12/reticle"
      PKG_DEPENDS="('glibc' 'gcc-libs' 'libx11' 'libxcursor' 'libxi' 'libxkbcommon' 'libxkbcommon-x11' 'wayland' 'hicolor-icon-theme')"
      PKG_OPTDEPENDS="('wl-clipboard: Wayland clipboard integration' 'tesseract: offline OCR text extraction' 'tesseract-data-eng: English language data for OCR' 'gst-plugin-pipewire: screen recording' 'gst-plugins-good: screen recording' 'ffmpeg: GIF recording')"
      ;;
    dropline)
      PKG_DESC="Local-first LAN and Tailscale file drop and clipboard sync"
      PKG_URL="https://github.com/novakr12/dropline"
      PKG_DEPENDS="('glibc' 'gcc-libs' 'libx11' 'libxcursor' 'libxi' 'libxkbcommon' 'libxkbcommon-x11' 'wayland' 'hicolor-icon-theme')"
      PKG_OPTDEPENDS="('wl-clipboard: Wayland clipboard sync' 'xdg-utils: open links and received files' 'libnotify: desktop transfer notifications')"
      ;;
    diascope)
      PKG_DESC="Private, folder-native photo and video gallery"
      PKG_URL="https://github.com/novakr12/diascope"
      PKG_DEPENDS="('glibc' 'gcc-libs' 'libx11' 'libxcursor' 'libxi' 'libxkbcommon' 'libxkbcommon-x11' 'wayland' 'hicolor-icon-theme')"
      PKG_OPTDEPENDS="('ffmpeg: video thumbnails and playback' 'libheif: HEIC and AVIF photos' 'xdg-utils: open videos in your video player')"
      ;;
    soundscape-desktop)
      PKG_DESC="Desktop app and MPRIS scrobbler for your Soundscape server"
      PKG_URL="https://github.com/novakr12/soundscape-desktop"
      PKG_DEPENDS="('glibc' 'gcc-libs' 'gtk4' 'webkitgtk-6.0' 'glib2' 'gstreamer' 'gst-plugins-base' 'gst-plugins-good' 'libx11' 'libxcursor' 'libxi' 'libxkbcommon' 'wayland' 'hicolor-icon-theme')"
      PKG_OPTDEPENDS="('gst-plugins-bad: additional audio codecs' 'gst-plugins-ugly: additional audio codecs' 'gst-libav: FFmpeg-based audio codecs')"
      ;;
    soundscape-native)
      PKG_DESC="Low-RAM native desktop player for Soundscape"
      PKG_URL="https://github.com/novakr12/soundscape-desktop"
      PKG_DEPENDS="('glibc' 'gcc-libs' 'glib2' 'libx11' 'libxcursor' 'libxi' 'libxkbcommon' 'libxkbcommon-x11' 'wayland' 'gstreamer' 'gst-plugins-base' 'gst-plugins-good' 'hicolor-icon-theme')"
      PKG_OPTDEPENDS="('gst-plugins-bad: additional audio codecs' 'gst-plugins-ugly: additional audio codecs' 'gst-libav: FFmpeg-based audio codecs')"
      ;;
    *)
      return 1
      ;;
  esac
}

shopt -s nullglob
declare -A built_pkgs=()
tarballs=("$tarballs_dir"/*-x86_64-linux.tar.gz)

for tarball in "${tarballs[@]}"; do
  base="$(basename "$tarball" -x86_64-linux.tar.gz)"
  # Split "<pkgname>-<version>" on the last dash before a digit.
  pkg_name="${base%-[0-9]*}"
  pkg_ver="${base#"${pkg_name}-"}"
  pkg_ver="${pkg_ver//-/_}"

  if ! pkg_meta "$pkg_name"; then
    echo "Skipping unrecognized tarball: $tarball"
    continue
  fi

  work="$(mktemp -d /tmp/archpkg.XXXXXX)"
  cp "$tarball" "$work/"
  tar_file="$(basename "$tarball")"

  cat > "$work/PKGBUILD" <<EOF
pkgname=${pkg_name}
pkgver=${pkg_ver}
pkgrel=1
pkgdesc='${PKG_DESC}'
arch=('x86_64')
url='${PKG_URL}'
license=('AGPL-3.0-or-later')
depends=${PKG_DEPENDS}
optdepends=${PKG_OPTDEPENDS}
options=('!strip' '!debug')
source=('${tar_file}')
sha256sums=('SKIP')

package() {
  local root="\${srcdir}/${base}-x86_64-linux"
  if [ -d "\$root/usr" ]; then
    cp -a "\$root/usr" "\$pkgdir/"
  fi
  if [ -f "\$root/LICENSE" ]; then
    install -Dm644 "\$root/LICENSE" "\$pkgdir/usr/share/licenses/\${pkgname}/LICENSE"
  fi
}
EOF

  chown -R builder:builder "$work"
  su - builder -c "cd '$work' && PKGDEST='$work' makepkg -f --noconfirm --nodeps"
  mv "$work"/*.pkg.tar.zst "$out_dir/"
  rm -rf "$work"
  built_pkgs["$pkg_name"]=1
done

if [ -n "$debs_dir" ]; then
  for deb in "$debs_dir"/*_amd64.deb; do
    base="$(basename "$deb" _amd64.deb)"
    pkg_name="${base%%_*}"
    pkg_ver="${base#*_}"
    pkg_ver="${pkg_ver//-/_}"

    if [ -n "${built_pkgs[$pkg_name]:-}" ]; then
      continue
    fi
    if ! pkg_meta "$pkg_name"; then
      echo "Skipping unrecognized deb: $deb"
      continue
    fi

    work="$(mktemp -d /tmp/archpkg.XXXXXX)"
    cp "$deb" "$work/"
    deb_file="$(basename "$deb")"

    cat > "$work/PKGBUILD" <<EOF
pkgname=${pkg_name}
pkgver=${pkg_ver}
pkgrel=1
pkgdesc='${PKG_DESC}'
arch=('x86_64')
url='${PKG_URL}'
license=('AGPL-3.0-or-later')
depends=${PKG_DEPENDS}
optdepends=${PKG_OPTDEPENDS}
options=('!strip' '!debug')
source=('${deb_file}')
noextract=('${deb_file}')
sha256sums=('SKIP')

package() {
  local tmp="\$srcdir/deb-extract"
  mkdir -p "\$tmp"
  bsdtar -xf "\$srcdir/${deb_file}" -C "\$tmp"
  bsdtar -xf "\$tmp"/data.tar.* -C "\$pkgdir"
  if [ -f "\$pkgdir/usr/share/doc/\${pkgname}/copyright" ]; then
    install -Dm644 "\$pkgdir/usr/share/doc/\${pkgname}/copyright" "\$pkgdir/usr/share/licenses/\${pkgname}/LICENSE"
  fi
}
EOF

    chown -R builder:builder "$work"
    su - builder -c "cd '$work' && PKGDEST='$work' makepkg -f --noconfirm --nodeps"
    mv "$work"/*.pkg.tar.zst "$out_dir/"
    rm -rf "$work"
    built_pkgs["$pkg_name"]=1
  done
fi

pkgs=("$out_dir"/*.pkg.tar.zst)
if [ "${#pkgs[@]}" -eq 0 ]; then
  echo "No Arch packages were produced" >&2
  exit 1
fi

for pkg in "${pkgs[@]}"; do
  gpg_sign "$pkg"
done

(
  cd "$out_dir"
  repo-add novakr12.db.tar.gz ./*.pkg.tar.zst
  gpg_sign novakr12.db.tar.gz
  gpg_sign novakr12.files.tar.gz
  # GitHub Pages does not preserve symlinks reliably, so copy the real files.
  rm -f novakr12.db novakr12.db.sig novakr12.files novakr12.files.sig
  cp novakr12.db.tar.gz novakr12.db
  cp novakr12.db.tar.gz.sig novakr12.db.sig
  cp novakr12.files.tar.gz novakr12.files
  cp novakr12.files.tar.gz.sig novakr12.files.sig
)

chmod -R a+rX "$out_dir"
ls -lh "$out_dir"
