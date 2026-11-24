#!/bin/sh

set -eu

cd "$SRCROOT/Binaries"
unzip -oq dciodvfy.zip dciodvfy

mkdir -p "$DERIVED_FILE_DIR"
touch "$DERIVED_FILE_DIR/UnzipBinaries.stamp"

exit 0
