#!/bin/sh
# Copyright (C) 2026 Roger Barthares
# SPDX-License-Identifier: GPL-3.0-only
# Refuse to build when a shipped document still names another release.
# The 1.35 release went out with a 1.34 source offer and 1.34 install
# commands, so every build checks README.md, SOURCE_OFFER.md and
# THIRD_PARTY_LICENSES.md against the version in packaging/build-deb.sh.
set -eu

SRC=${1:-$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)}
V=$(sed -n 's/^V=//p' "$SRC/packaging/build-deb.sh")
[ -n "$V" ] || { echo "could not read V= from packaging/build-deb.sh" >&2; exit 1; }

# a package name with any version other than this one is stale
STALE=$(grep -hoE 'ariance-music-center[-_][0-9]+(\.[0-9]+)+' \
             "$SRC/README.md" "$SRC/SOURCE_OFFER.md" \
         | grep -vE "[-_]${V}$" | sort -u)
if [ -n "$STALE" ]; then
    echo "docs still name another release:" >&2
    printf '%s\n' "$STALE" >&2
    exit 1
fi

need() {  # file, exact text
    grep -qF "$2" "$SRC/$1" || {
        echo "$1 does not say: $2" >&2
        exit 1
    }
}
need README.md "# Ariance Music Center ${V}"
need README.md "The ${V} source and package were checked with"
need ariance.py "VERSION = \"${V}\""
need SOURCE_OFFER.md "Corresponding Source for Ariance Music Center ${V}"
need SOURCE_OFFER.md "version ${V} is distributed with the release as"
need SOURCE_OFFER.md "the date Ariance Music Center ${V} is distributed"
need SOURCE_OFFER.md "The versions bundled in ${V} include the following"
need SOURCE_OFFER.md "release-${V}/"
need THIRD_PARTY_LICENSES.md "Target: Ariance Music Center ${V}"
