#!/bin/bash
# Copyright (C) 2026 Roger Barthares
# SPDX-License-Identifier: GPL-3.0-only
# Build ariance-music-center_<version>_x86_64.AppImage from the source tree.
#
# The image is one file for every distribution: it carries the app, the bundled
# Qt/PySide6, the helper libraries and a portable CPython, so it needs no root,
# no install, no distribution Qt and no distribution python3. It reads the same
# ~/Ariance and ~/.cache/Ariance folders as the .deb and the source archive.
#
#   bash packaging/build-appimage.sh            # build the AppImage
#   bash packaging/build-appimage.sh --appdir   # stop after the AppDir (debugging)
#
# FUSE is only needed to mount the image. On a system without FUSE 2, either
# install libfuse2 or start it as:
#
#   ./ariance-music-center_<version>_x86_64.AppImage --appimage-extract-and-run
#
# The version comes from packaging/build-deb.sh, so the .deb and the AppImage
# always carry the same number. The portable CPython and appimagetool are cached
# in ~/.cache/nmc-build (NMC_TOOLS_DIR moves that); NMC_PYTHON_DIR and
# NMC_APPIMAGETOOL point at copies already on disk, for an offline build.
set -euo pipefail

SRC=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
V=$(sed -n 's/^V=//p' "$SRC/packaging/build-deb.sh" | head -n 1)
[ -n "$V" ] || { echo "could not read V= from packaging/build-deb.sh" >&2; exit 1; }

PKG=ariance-music-center
ARCH=x86_64
NAME=${PKG}_${V}_${ARCH}.AppImage
RELEASE_DIR=${NMC_RELEASE_DIR:-$SRC/release-$V}
DOWNLOADS_DIR=${NMC_DOWNLOADS_DIR:-$HOME/Downloads/NMC}
TOOLS=${NMC_TOOLS_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/nmc-build}

# A relocatable CPython built against glibc 2.17, so the image does not need the
# distribution's python3 and does not raise the glibc floor the bundled Qt
# libraries already set. Pinned by version and checksum: the build is the same
# every time, and an unpacked copy can be reused with NMC_PYTHON_DIR.
PY_VERSION=3.12.16
PY_BUILD=20261124
PY_SHA256=7e1adaea26c959d13aa1120be1ae62a1ea1bb52adcb382679fffe9217e22adff
PY_SERIES=${PY_VERSION%.*}
PY_CACHE=$TOOLS/cpython-$PY_VERSION
PY_URL="https://github.com/astral-sh/python-build-standalone/releases/download/$PY_BUILD/cpython-$PY_VERSION%2B$PY_BUILD-$ARCH-unknown-linux-gnu-install_only_stripped.tar.gz"

test -f "$SRC/ariance.py"
test -d "$SRC/assets/PySide6"

# ---------------- the portable interpreter ----------------
portable_python() {
    if [ -n "${NMC_PYTHON_DIR:-}" ]; then
        [ -x "$NMC_PYTHON_DIR/bin/python3" ] || {
            echo "NMC_PYTHON_DIR does not hold bin/python3: $NMC_PYTHON_DIR" >&2
            exit 1
        }
        printf '%s\n' "$NMC_PYTHON_DIR"
        return
    fi
    if [ ! -x "$PY_CACHE/bin/python3" ]; then
        echo "fetching portable CPython $PY_VERSION into $PY_CACHE" >&2
        mkdir -p "$TOOLS"
        rm -rf "$TOOLS/cpython-download"
        mkdir -p "$TOOLS/cpython-download"
        if ! (
            cd "$TOOLS/cpython-download"
            curl -fL --retry 3 --retry-delay 2 -o python.tar.gz "$PY_URL"
            echo "$PY_SHA256  python.tar.gz" | sha256sum -c - >&2
            tar -xzf python.tar.gz
        ); then
            rm -rf "$TOOLS/cpython-download"
            echo "could not download CPython $PY_VERSION." >&2
            echo "Set NMC_PYTHON_DIR to an unpacked python-build-standalone tree." >&2
            exit 1
        fi
        rm -rf "$PY_CACHE"
        mv "$TOOLS/cpython-download/python" "$PY_CACHE"
        rm -rf "$TOOLS/cpython-download"
    fi
    printf '%s\n' "$PY_CACHE"
}

# ---------------- appimagetool ----------------
appimagetool_bin() {
    if [ -n "${NMC_APPIMAGETOOL:-}" ]; then
        [ -x "$NMC_APPIMAGETOOL" ] || {
            echo "NMC_APPIMAGETOOL is not executable: $NMC_APPIMAGETOOL" >&2
            exit 1
        }
        printf '%s\n' "$NMC_APPIMAGETOOL"
        return
    fi
    if command -v appimagetool >/dev/null 2>&1; then
        command -v appimagetool
        return
    fi
    local tool=$TOOLS/appimagetool-$ARCH.AppImage
    if [ ! -x "$tool" ]; then
        echo "fetching appimagetool into $tool" >&2
        mkdir -p "$TOOLS"
        curl -fL --retry 3 --retry-delay 2 -o "$tool" \
            "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-$ARCH.AppImage"
        chmod +x "$tool"
    fi
    printf '%s\n' "$tool"
}

# ---------------- icons ----------------
# One source image (ariance.png) becomes every size the desktop asks for, so the
# menu, the dock and the software centre all get a sharp copy.
write_icons() {
    local python=$1 appdir=$2
    QT_QPA_PLATFORM=offscreen PYTHONPATH="$SRC/assets" "$python" - "$SRC/ariance.png" "$appdir" <<'PY'
import os
import sys

from PySide6.QtCore import Qt
from PySide6.QtGui import QGuiApplication, QImage

source, appdir = sys.argv[1], sys.argv[2]
QGuiApplication([])                 # loads the image plugins
image = QImage(source)
if image.isNull():
    raise SystemExit("could not read " + source)
for size in (16, 24, 32, 48, 64, 128, 256, 512):
    folder = os.path.join(appdir, "usr/share/icons/hicolor",
                          "%dx%d/apps" % (size, size))
    os.makedirs(folder, exist_ok=True)
    image.scaled(size, size, Qt.KeepAspectRatio, Qt.SmoothTransformation).save(
        os.path.join(folder, "ariance-music-center.png"), "PNG")
root = image.scaled(256, 256, Qt.KeepAspectRatio, Qt.SmoothTransformation)
root.save(os.path.join(appdir, "ariance-music-center.png"), "PNG")
root.save(os.path.join(appdir, ".DirIcon"), "PNG")
PY
}

KEEP=0
case "${1:-}" in
    --appdir) KEEP=1 ;;
    "") ;;
    *) echo "usage: $0 [--appdir]" >&2; exit 2 ;;
esac

mkdir -p "$RELEASE_DIR"
if [ "$KEEP" = 1 ]; then
    APPDIR=$RELEASE_DIR/AppDir
    rm -rf "$APPDIR"
else
    STAGE=$(mktemp -d "/tmp/appimage$V-XXXXXX")
    trap 'rm -rf "$STAGE"' EXIT
    APPDIR=$STAGE/AppDir
fi
APP=$APPDIR/usr/lib/$PKG
mkdir -p "$APP" "$APPDIR/usr/bin" "$APPDIR/usr/share/applications" \
         "$APPDIR/usr/share/metainfo" "$APPDIR/usr/share/doc/$PKG/LICENSES"

# only what the app runs on: the script, the launcher, the icons, the docs and
# the bundled runtime.  The tests, the packaging scripts and the screenshot
# folder stay in the source tree; they are development material.
cp -a "$SRC/run.sh" "$SRC/ariance.py" "$SRC/ariance.png" "$SRC/sync-log.png" \
      "$SRC/README.md" "$SRC/THIRD_PARTY_LICENSES.md" "$SRC/requirements.txt" \
      "$SRC/assets" "$APP/"
cp -a "$SRC/LICENSES/." "$APPDIR/usr/share/doc/$PKG/LICENSES/"
for doc in LICENSE SOURCE_OFFER.md TRADEMARK.md PROVENANCE.md; do
    cp -a "$SRC/$doc" "$APPDIR/usr/share/doc/$PKG/"
done
find "$APPDIR" -name '__pycache__' -type d -prune -exec rm -rf {} +
find "$APPDIR" -name '*.pyc' -delete
# the image is read by whoever runs it, not just by its builder
find "$APPDIR" -type d -exec chmod 0755 {} +
find "$APPDIR" -type f -exec chmod 0644 {} +
chmod 0755 "$APP/run.sh"

# The interpreter goes in last, so the chmod pass above cannot strip its
# execute bits.  The interpreter is statically linked; Tk, the test suite,
# idlelib, the header files and pip are never used by the app, so they are left
# out rather than carried in every download.
PYROOT=$(portable_python)
cp -a "$PYROOT" "$APP/python"
rm -rf "$APP/python"/{include,share} \
       "$APP/python"/bin/{2to3,2to3-3.12,idle3,idle3.12,pydoc3,pydoc3.12,pip,pip3,pip3.12,python3.12-config,python3-config} \
       "$APP/python/lib"/{pkgconfig,tcl9,tcl9.0,tk9.0,itcl4.3.8,thread3.0.6} \
       "$APP/python/lib"/libtcl* "$APP/python/lib"/libtk* "$APP/python/lib"/libpython3*
rm -rf "$APP/python/lib/python$PY_SERIES"/{test,idlelib,tkinter,turtledemo,ensurepip,lib2to3} \
       "$APP/python/lib/python$PY_SERIES"/lib-dynload/_tkinter* \
       "$APP/python/lib/python$PY_SERIES"/site-packages/pip \
       "$APP/python/lib/python$PY_SERIES"/site-packages/pip-*
find "$APP/python" -name '__pycache__' -type d -prune -exec rm -rf {} +
find "$APP/python" -name '*.pyc' -delete
chmod -R a+rX "$APP/python"

# No BUNDLE_VERSION here: the AppImage is mounted read-only, so run.sh runs the
# app in place instead of copying it into ~/.cache/Ariance on every version.
cat > "$APPDIR/AppRun" <<'APPRUN'
#!/bin/sh
# Ariance Music Center, started from the AppImage mount (or an extracted copy).
HERE=$(CDPATH= cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
APP="$HERE/usr/lib/ariance-music-center"
APPDIR=$HERE
PYTHON="$APP/python/bin/python3"
export APPDIR PYTHON
exec "$APP/run.sh" "$@"
APPRUN
chmod 0755 "$APPDIR/AppRun"

# The runtime puts usr/bin on PATH, so the desktop entry's Exec and TryExec find
# the app both inside the image and when the entry is copied to the system.
cat > "$APPDIR/usr/bin/$PKG" <<'WRAPPER'
#!/bin/sh
HERE=$(CDPATH= cd -- "$(dirname -- "$(readlink -f -- "$0")")/../.." && pwd)
exec "$HERE/AppRun" "$@"
WRAPPER
chmod 0755 "$APPDIR/usr/bin/$PKG"

write_desktop() {
    cat > "$1" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Ariance Music Center
GenericName=Music Player
Comment=Music library, player and tagger
Exec=$PKG %U
TryExec=$PKG
Icon=$PKG
Terminal=false
Categories=AudioVideo;Audio;Player;Qt;
Keywords=music;audio;player;library;cd;sync;mp3;flac;
StartupNotify=true
X-AppImage-Version=$V
DESKTOP
}
write_desktop "$APPDIR/$PKG.desktop"
write_desktop "$APPDIR/usr/share/applications/$PKG.desktop"

cat > "$APPDIR/usr/share/metainfo/com.github.blaz101.ArianceMusicCenter.metainfo.xml" <<METAINFO
<?xml version="1.0" encoding="UTF-8"?>
<component type="desktop-application">
  <id>com.github.blaz101.ArianceMusicCenter</id>
  <name>Ariance Music Center</name>
  <summary>Music library, player and tagger</summary>
  <metadata_license>CC0-1.0</metadata_license>
  <project_license>GPL-3.0-only</project_license>
  <developer id="com.github.blaz101">
    <name>Roger Barthares</name>
  </developer>
  <description>
    <p>
      Ariance Music Center plays and tags a local music library, rips and burns
      audio CDs with buffering so the drive is not read during playback, and
      syncs to USB players, iPods and MTP phones.
    </p>
    <p>
      It keeps its settings and library in ~/Ariance and its caches in
      ~/.cache/Ariance. The AppImage brings its own Qt and Python, so it needs
      no distribution packages and no installation.
    </p>
  </description>
  <launchable type="desktop-id">$PKG.desktop</launchable>
  <url type="homepage">https://github.com/blaz101/Ariance-Music-Center</url>
  <categories>
    <category>AudioVideo</category>
    <category>Audio</category>
    <category>Player</category>
  </categories>
  <content_rating type="oars-1.1"/>
  <releases>
    <release version="$V" date="$(date +%Y-%m-%d)"/>
  </releases>
</component>
METAINFO

write_icons "$APP/python/bin/python3" "$APPDIR"

desktop-file-validate "$APPDIR/$PKG.desktop" 2>/dev/null || true

if [ "$KEEP" = 1 ]; then
    echo "AppDir built in $APPDIR"
    "$APPDIR/AppRun" --check
    exit 0
fi

TOOL=$(appimagetool_bin)
COMP=gzip                      # the one every squashfs reader has
if mksquashfs -help 2>&1 | grep -qw zstd; then
    COMP=zstd
fi

mkdir -p "$DOWNLOADS_DIR"
rm -f "$RELEASE_DIR/$NAME"
ARCH=$ARCH APPIMAGE_EXTRACT_AND_RUN=1 "$TOOL" --comp "$COMP" "$APPDIR" "$RELEASE_DIR/$NAME"
cp -f "$RELEASE_DIR/$NAME" "$DOWNLOADS_DIR/"
ls -lh "$RELEASE_DIR/$NAME" "$DOWNLOADS_DIR/$NAME"
