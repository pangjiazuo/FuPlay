#!/bin/sh
set -eu

# Only a local Debug build may contain a bundled accessory identity.
if [ "${1:-}" = "--export" ]; then
    src="$(cd "$(dirname "$0")/.." && pwd)/offline-mfi"
    umask 077
    dst="$src/FuPlay-Identity.plist"
else
    src="$SRCROOT/offline-mfi"
    dst="${TARGET_BUILD_DIR:?}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?}/Identity"
    # Never reuse credentials from an earlier incremental build.
    rm -rf "$dst"
    [ "$CONFIGURATION" = Debug ] || exit 0
    [ -f "$src/certificate.p7b" ] && [ -f "$src/identity.pk8" ] || exit 0
    mkdir -p "$dst"
fi

openssl pkcs7 -inform DER -in "$src/certificate.p7b" -print_certs |
    openssl x509 -outform DER |
    xcrun --sdk macosx swift "$(dirname "$0")/prepare_identity.swift" "$src" "$dst" "${1:-}"
