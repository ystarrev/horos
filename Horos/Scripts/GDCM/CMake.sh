#!/bin/sh

export PATH="$PATH:/opt/local/bin:/opt/local/sbin:/opt/homebrew/bin/"

path="$( cd "$(dirname "${BASH_SOURCE[0]}")" && pwd )/$(basename "${BASH_SOURCE[0]}")"
cd "$TARGET_NAME"; pwd

env=$(env|sort|grep -v 'LLBUILD_BUILD_ID=\|LLBUILD_LANE_ID=\|LLBUILD_TASK_ID=\|Apple_PubSub_Socket_Render=\|DISPLAY=\|SHLVL=\|SSH_AUTH_SOCK=\|SECURITYSESSIONID=')
hash="$(git describe --always --tags --dirty) $(md5 -q "$path")-$(md5 -qs "$env")"

set -e; set -o xtrace

source_dir="$PROJECT_DIR/$TARGET_NAME"
# Refuse local source patches rather than silently shipping a modified toolkit.
if ! git -C "$source_dir" diff --quiet HEAD --; then
    echo "error: GDCM has local source changes. Restore the submodule to its pinned upstream revision before building." >&2
    exit 1
fi

cmake_dir="$TARGET_TEMP_DIR/CMake"
install_dir="$TARGET_TEMP_DIR/Install"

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

export CC=clang
export CXX=clang

archs=$(printf '%s' "$ARCHS" | tr ' ' ';')
if [ -z "$archs" ]; then
    archs="$NATIVE_ARCH_ACTUAL"
fi

args=( "$source_dir" )
cfs=( $OTHER_CFLAGS )
cxxfs=( $OTHER_CPLUSPLUSFLAGS )

# Newer AppleClang warns on GDCM's raw memcpy usage for legacy value types.
# This is third-party code and the warning is noisy but not actionable here.
cxxfs+=( -Wno-nontrivial-memcall )

args+=(-DGDCM_DOCUMENTATION=OFF)
args+=(-DGDCM_BUILD_TESTING=OFF)
args+=(-DGDCM_BUILD_DOCBOOK_MANPAGES=OFF)
args+=(-DCMAKE_POLICY_VERSION_MINIMUM=3.5)

args+=(-DGDCM_USE_SYSTEM_OPENJPEG=ON)

args+=(-DCMAKE_IGNORE_PATH="/opt/local/include;/opt/local/lib")

openjpeg_install="$CONFIGURATION_TEMP_DIR/OpenJPEG.build/Install"
# GDCM uses pkg-config to read the version of the bundled OpenJPEG.
export PKG_CONFIG_PATH="$openjpeg_install/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
openjpeg_include="$openjpeg_install/include/OpenJPEG"
if [ ! -d "$openjpeg_include" ]; then
    openjpeg_include="$openjpeg_install/include/openjpeg-2.5"
fi
if [ ! -d "$openjpeg_include" ]; then
    openjpeg_include="$openjpeg_install/include/openjpeg-2.3"
fi
args+=(-DOPENJPEG_LIBRARIES="$openjpeg_install/lib/libopenjp2.a")
args+=(-DOPENJPEG_INCLUDE_DIRS="$openjpeg_include")

# Keep JPEG-LS self-contained using GDCM's bundled codec.
args+=(-DGDCM_USE_SYSTEM_CHARLS=OFF)

args+=(-DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET")
args+=(-DCMAKE_OSX_ARCHITECTURES="$archs")

args+=(-DCMAKE_INSTALL_PREFIX="$TARGET_TEMP_DIR/Install")
args+=(-DGDCM_INSTALL_INCLUDE_DIR="include/GDCM")

if [ "$CONFIGURATION" = 'Debug' ]; then
    cxxfs+=( -g )
else
    cxxfs+=( -O2 )
fi

if [ ! -z "$CLANG_CXX_LIBRARY" ] && [ "$CLANG_CXX_LIBRARY" != 'compiler-default' ]; then
    cxxfs+=(-stdlib="$CLANG_CXX_LIBRARY")
fi

if [ ! -z "$CLANG_CXX_LANGUAGE_STANDARD" ]; then
    cxxfs+=(-std="$CLANG_CXX_LANGUAGE_STANDARD")
fi

if [ ${#cfs[@]} -ne 0 ]; then
    cfss="${cfs[@]}"
    args+=( -DCMAKE_C_FLAGS="$cfss" )
fi
if [ ${#cxxfs[@]} -ne 0 ]; then
    cxxfss="${cxxfs[@]}"
    args+=( -DCMAKE_CXX_FLAGS="$cxxfss" )
fi

cd "$cmake_dir"
cmake "${args[@]}"

echo "$hash" > "$cmake_dir/.buildhash"
echo "$env" > "$cmake_dir/.cmakeenv"
touch "$TARGET_TEMP_DIR/CMake.stamp"

exit 0
