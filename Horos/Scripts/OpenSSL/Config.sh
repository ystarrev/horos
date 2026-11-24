#!/bin/sh

export PATH="$PATH:/opt/local/bin:/opt/local/sbin:/opt/homebrew/bin/"

path="$( cd "$(dirname "${BASH_SOURCE[0]}")" && pwd )/$(basename "${BASH_SOURCE[0]}")"
cd "$TARGET_NAME"; pwd

env=$(env|sort|grep -v 'LLBUILD_BUILD_ID=\|LLBUILD_LANE_ID=\|LLBUILD_TASK_ID=\|Apple_PubSub_Socket_Render=\|DISPLAY=\|SHLVL=\|SSH_AUTH_SOCK=\|SECURITYSESSIONID=')
hash="$(git describe --always --tags --dirty) $(md5 -q "$path")-$(md5 -qs "$env")"

set -e; set -o xtrace; set -o pipefail

source_dir="$PROJECT_DIR/$TARGET_NAME"
# Refuse local source patches rather than silently shipping a modified library.
if ! git -C "$source_dir" diff --quiet HEAD --; then
    echo "error: OpenSSL has local source changes. Restore the submodule to its pinned upstream revision before building." >&2
    exit 1
fi

cmake_dir="$TARGET_TEMP_DIR/Config"
install_dir="$TARGET_TEMP_DIR/Install"

mkdir -p "$cmake_dir"; cd "$cmake_dir"
if [ -e Makefile -a -f .cmakehash ] && [ "$(cat '.cmakehash')" = "$hash" ]; then
    touch "$TARGET_TEMP_DIR/Config.stamp"
    exit 0
fi

if [ -e ".cmakeenv" ]; then
echo "Rebuilding.."
cat '.cmakeenv'
echo "$env"
fi


command -v pkg-config >/dev/null 2>&1 || { echo >&2 "error: building $TARGET_NAME requires pkg-config. Please install pkg-config. Aborting."; exit 1; }

# Clean stale temp paths first; they can exist as files or dirs from aborted runs.
rm -Rf "$cmake_dir.tmp" "$install_dir.tmp"
mv "$cmake_dir" "$cmake_dir.tmp"
[ -d "$install_dir" ] && mv "$install_dir" "$install_dir.tmp"
rm -Rf "$cmake_dir.tmp" "$install_dir.tmp"
mkdir -p "$cmake_dir"

cd "$cmake_dir"
find "$cmake_dir" -mindepth 1 -maxdepth 1 ! -name rsync.log -exec rm -rf {} +
ditto "$source_dir" "$cmake_dir"

export CC=clang
export CXX=clang
export PERL=/usr/bin/perl

configure_args=( --prefix="$TARGET_TEMP_DIR/Install" --openssldir="$TARGET_TEMP_DIR/Install" -w -mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET )
#cfs=($OTHER_CFLAGS)
#cxxfs=($OTHER_CPLUSPLUSFLAGS)

#args+=(-DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET")
#args+=(-DCMAKE_OSX_ARCHITECTURES="$ARCHS")

# ./Configure performs configuration; ./config is redundant and can fail under xcodebuild.

#cfs+=(-Wno-sometimes-uninitialized)
#cxxfs+=(-Wno-sometimes-uninitialized)

#if [ ! -z "$CLANG_CXX_LIBRARY" ] && [ "$CLANG_CXX_LIBRARY" != 'compiler-default' ]; then
#    cxxfs+=(-stdlib="$CLANG_CXX_LIBRARY")
#fi
#
#if [ ! -z "$CLANG_CXX_LANGUAGE_STANDARD" ]; then
#    cxxfs+=(-std="$CLANG_CXX_LANGUAGE_STANDARD")
#fi

#if [ ${#cfs[@]} -ne 0 ]; then
#    cfss="${cfs[@]}"
#    configure_args+=(-DCMAKE_C_FLAGS="$cfss")
#fi
#if [ ${#cxxfs[@]} -ne 0 ]; then
#    cxxfss="${cxxfs[@]}"
#    configure_args+=(-DCMAKE_CXX_FLAGS="$cxxfss")
#fi

cd "$cmake_dir"

# Use a single arch for OpenSSL Configure (ARCHS can be a list)
arch="${ARCHS%% *}"
if [ -z "$arch" ]; then
    arch="$NATIVE_ARCH_ACTUAL"
fi

if [ "$CONFIGURATION" = 'Debug' ]; then
    configure_args+=( --debug )
fi

set +e
./Configure "${configure_args[@]}" "darwin64-$arch-cc" no-shared no-tests 2>&1 | tee "$cmake_dir/configure.log"
configure_status=${PIPESTATUS[0]}
set -e
if [ $configure_status -ne 0 ]; then
    echo "OpenSSL ./Configure failed with exit code $configure_status" >&2
    exit $configure_status
fi

echo "$hash" > "$cmake_dir/.cmakehash"
echo "$env" > "$cmake_dir/.cmakeenv"
touch "$TARGET_TEMP_DIR/Config.stamp"

exit 0
