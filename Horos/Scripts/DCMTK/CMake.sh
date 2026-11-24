#!/bin/sh

export PATH="$PATH:/opt/local/bin:/opt/local/sbin:/opt/homebrew/bin/"

set -e; set -o xtrace

source_dir="$PROJECT_DIR/$TARGET_NAME"
cmake_dir="$TARGET_TEMP_DIR/CMake"
install_dir="$TARGET_TEMP_DIR/Install"

# Refuse stale local patches rather than silently shipping a modified toolkit.
if ! git -C "$source_dir" diff --quiet HEAD --; then
    echo "error: DCMTK has local source changes. Restore the submodule to its pinned upstream revision before building."
    exit 1
fi

path="$( cd "$(dirname "${BASH_SOURCE[0]}")" && pwd )/$(basename "${BASH_SOURCE[0]}")"
cd "$TARGET_NAME"; pwd

env=$(env|sort|grep -v 'LLBUILD_BUILD_ID=\|LLBUILD_LANE_ID=\|LLBUILD_TASK_ID=\|Apple_PubSub_Socket_Render=\|DISPLAY=\|SHLVL=\|SSH_AUTH_SOCK=\|SECURITYSESSIONID=')
# OpenSSL major upgrades require fresh DCMTK feature detection and TLS objects.
openssl_revision="$(git -C "$PROJECT_DIR/OpenSSL" rev-parse HEAD)"
hash="$(git describe --always --tags --dirty) OpenSSL=$openssl_revision $(md5 -q "$path")-$(md5 -qs "$env")"

mkdir -p "$cmake_dir"; cd "$cmake_dir"
if [ -e "$cmake_dir/Makefile" -a -f "$cmake_dir/.buildhash" ] && [ "$(cat "$cmake_dir/.buildhash")" == "$hash" ]; then
    touch "$TARGET_TEMP_DIR/CMake.stamp"
    exit 0
fi

if [ -e ".cmakeenv" ]; then
    echo "Rebuilding.."
    cat '.cmakeenv'
    echo "$env"
fi

command -v cmake >/dev/null 2>&1 || { echo >&2 "error: building $TARGET_NAME requires CMake. Please install CMake. Aborting."; exit 1; }
command -v pkg-config >/dev/null 2>&1 || { echo >&2 "error: building $TARGET_NAME requires pkg-config. Please install pkg-config. Aborting."; exit 1; }

mv "$cmake_dir" "$cmake_dir.tmp"
[ -d "$install_dir" ] && mv "$install_dir" "$install_dir.tmp"
rm -Rf "$cmake_dir.tmp" "$install_dir.tmp"
mkdir -p "$cmake_dir";

if [ "$ONLY_ACTIVE_ARCH" = "YES" ] && [ -n "$NATIVE_ARCH_ACTUAL" ] && [ "$NATIVE_ARCH_ACTUAL" != "undefined_arch" ]; then
    archs="$NATIVE_ARCH_ACTUAL"
else
    archs=$(printf '%s' "$ARCHS" | tr ' ' ';')
    if [ -z "$archs" ]; then
        archs="$NATIVE_ARCH_ACTUAL"
    fi
fi

args=( "$source_dir" )
cfs=( $OTHER_CFLAGS )
cxxfs=( $OTHER_CPLUSPLUSFLAGS )

# The bundled IJG sources intentionally use comma-separated increments.
# Keep project warning policy from producing diagnostics inside the DCMTK
# submodule without carrying local patches to third-party code.
cfs+=( -Wno-comma )

args+=(-Wno-dev)
args+=(-DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET")
args+=(-DCMAKE_OSX_ARCHITECTURES="$archs")
# Match Horos and its bridge, and make the DCMTK STL ABI choice explicit.
args+=(-DCMAKE_CXX_STANDARD=17)
args+=(-DDCMTK_ENABLE_STL=ON)
args+=(-DDCMTK_ENABLE_MANPAGES=OFF)
# macOS deprecates readdir_r. Select DCMTK's existing readdir implementation.
args+=(-DHAVE_READDIR_R:BOOL=OFF)
args+=(-DCMAKE_POLICY_VERSION_MINIMUM=3.5)

args+=(-DCMAKE_INSTALL_PREFIX="$install_dir")

args+=(-DCMAKE_IGNORE_PATH="/opt/local/include;/opt/local/lib;/opt/homebrew/include;/opt/homebrew/lib")

# Build only the DCMTK modules used by Horos.
args+=(-DDCMTK_MODULES=ofstd\;oflog\;oficonv\;dcmdata\;dcmimgle\;dcmimage\;dcmjpeg\;dcmjpls\;dcmtls\;dcmnet\;dcmsr\;dcmwlm\;dcmqrdb\;dcmrt\;dcmiod\;dcmfg\;dcmseg\;dcmtract\;dcmpmap\;dcmect\;dcmapps)

export PKG_CONFIG_PATH="$CONFIGURATION_TEMP_DIR/OpenJPEG.build/Install/lib/pkgconfig"

#cxxfs+=( -I/usr/local/opt/openssl/include )

if [ "$CONFIGURATION" = 'Debug' ]; then
    cxxfs+=( -g )
else
    cxxfs+=( -O2 )
fi

if [ ${#cfs[@]} -ne 0 ]; then
    cfss="${cfs[@]}"
    args+=( -DCMAKE_C_FLAGS="$cfss" )
fi
if [ ${#cxxfs[@]} -ne 0 ]; then
    cxxfss="${cxxfs[@]}"
    args+=( -DCMAKE_CXX_FLAGS="$cxxfss" )
fi

args+=(-DDCMTK_WITH_OPENSSL=ON)
args+=(-DOPENSSL_ROOT_DIR="$CONFIGURATION_TEMP_DIR/OpenSSL.build/Install")
args+=(-DOPENSSL_USE_STATIC_LIBS=ON)
args+=(-DOPENSSL_CRYPTO_LIBRARY="$CONFIGURATION_TEMP_DIR/OpenSSL.build/Install/lib/libcrypto.a")
args+=(-DOPENSSL_INCLUDE_DIR="$CONFIGURATION_TEMP_DIR/OpenSSL.build/Install/include")
args+=(-DOPENSSL_SSL_LIBRARY="$CONFIGURATION_TEMP_DIR/OpenSSL.build/Install/lib/libssl.a")

cd "$cmake_dir"
cmake "${args[@]}"

echo "$hash" > "$cmake_dir/.buildhash"
echo "$env" > "$cmake_dir/.cmakeenv"
touch "$TARGET_TEMP_DIR/CMake.stamp"

exit 0
