#!/bin/bash
# Builds the Java runtime the app embeds: OpenJDK's iOS port (the Zero interpreter, since iOS
# forbids generated code) as static libraries, plus the java.home it boots from.
#
#   .github/ios/build-jvm.sh ios-device|ios-simulator <output dir>
#
# Uses NucleusFramework/openjdk-mobile's recipe (build.sh and its patches) at a reviewed commit, on
# an OpenJDK release tag. Output: <output dir>/jvm-<target>.tar.gz with static/ (libjvm.a and the
# JDK's native libraries), include/ (jni.h) and lib/ (java.home: conf, lib, modules/<module>).
#
# Needs macOS with Xcode, autoconf and a boot JDK 26 or 27 (BOOT_JDK).
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd) # before any cd: $0 may be a relative path
TARGET=${1:?ios-device or ios-simulator}
OUT=$(mkdir -p "${2:?output dir}" && cd "$2" && pwd)
WORK=${WORK:-$PWD/jvm-work}

RECIPE_REPO=https://github.com/NucleusFramework/openjdk-mobile.git
RECIPE_COMMIT=${RECIPE_COMMIT:?}
JDK_REPO=https://github.com/openjdk/jdk27u.git
JDK_TAG=${JDK_TAG:?}
# Modules the extension host needs: java.xml (APK manifests, logging config), jdk.zipfs (dex2jar
# reads and writes JARs as zip file systems), jdk.charsets (EUC-KR, Shift_JIS, GBK... that some
# sources use) and jdk.localedata (non-English date formats sources parse).
MODULES=${JVM_MODULES:?}
EXTRA_MODULE_TARGETS="java.xml-java jdk.zipfs-java jdk.charsets-java jdk.localedata-java"
EXTRA_NATIVE_LIBS="management"

# Downloads the recipe makes, pinned here: Gluon's support zip (only its CUPS headers are used)
# and libffi's source release. An empty hash prints the actual one instead of failing.
SUPPORT_URL=https://download2.gluonhq.com/mobile/mobile-support-20250106.zip
SUPPORT_SHA256=${SUPPORT_SHA256:-}
LIBFFI_VERSION=3.5.2
LIBFFI_URL=https://github.com/libffi/libffi/releases/download/v$LIBFFI_VERSION/libffi-$LIBFFI_VERSION.tar.gz
LIBFFI_SHA256=${LIBFFI_SHA256:-}

verify() { # file expected-sha256 name
    local actual
    actual=$(shasum -a 256 "$1" | cut -d' ' -f1)
    if [ -z "$2" ]; then
        echo "::warning::$3 is not pinned; its SHA-256 is $actual"
    elif [ "$actual" != "$2" ]; then
        echo "::error::$3 checksum mismatch: expected $2, got $actual" >&2
        exit 1
    fi
}

mkdir -p "$WORK" && cd "$WORK"

# The recipe, at the reviewed commit
if [ ! -d recipe ]; then
    git init -q recipe
    git -C recipe fetch -q --depth 1 "$RECIPE_REPO" "$RECIPE_COMMIT"
    git -C recipe checkout -q FETCH_HEAD
fi
[ "$(git -C recipe rev-parse HEAD)" = "$RECIPE_COMMIT" ] || { echo "Recipe isn't at $RECIPE_COMMIT" >&2; exit 1; }

# Let the recipe build the extra modules' classes too.
sed -i '' 's/^EXTRA_TARGETS="\(.*\)"$/EXTRA_TARGETS="\1 ${MORE_TARGETS:-}"/' recipe/build.sh
grep -q 'MORE_TARGETS' recipe/build.sh || { echo "Couldn't add module targets to build.sh" >&2; exit 1; }

# After build.sh applies its patches (and before it builds), let java.home come from JAVA_HOME.
POST_PATCH=$HERE/patch-java-home.sh
perl -0pi -e 's{\nmkdir -p "\$WORK"\n}{\nbash "\$POST_PATCH" "\$SRC"\nmkdir -p "\$WORK"\n}' recipe/build.sh
grep -q 'bash "$POST_PATCH" "$SRC"' recipe/build.sh || { echo "Couldn't hook the java.home patch into build.sh" >&2; exit 1; }
export POST_PATCH

# OpenJDK at the release tag (build.sh applies its patches with git apply, so this is a git checkout)
if [ ! -d jdk ]; then
    git init -q jdk
    git -C jdk fetch -q --depth 1 "$JDK_REPO" "refs/tags/$JDK_TAG:refs/tags/$JDK_TAG"
    git -C jdk checkout -q "$JDK_TAG"
fi

# Pre-fetch and verify what build.sh would download; it reuses these when present.
mobile=jdk/build/mobile-runtime
mkdir -p "$mobile"
if [ ! -d "$mobile/support" ]; then
    curl -sSfL --retry 5 --retry-delay 3 --retry-all-errors --connect-timeout 30 --max-time 300 \
        -o "$mobile/support.zip" "$SUPPORT_URL"
    verify "$mobile/support.zip" "$SUPPORT_SHA256" "Gluon support zip"
    unzip -q -o "$mobile/support.zip" -d "$mobile/support"
fi
if [ ! -d "$mobile/libffi-$LIBFFI_VERSION" ]; then
    curl -sSfL --retry 5 --retry-delay 3 --retry-all-errors --connect-timeout 30 --max-time 300 \
        -o "$mobile/libffi.tar.gz" "$LIBFFI_URL"
    verify "$mobile/libffi.tar.gz" "$LIBFFI_SHA256" "libffi $LIBFFI_VERSION"
    tar xzf "$mobile/libffi.tar.gz" -C "$mobile"
fi

MODULES="$MODULES" MORE_TARGETS="$EXTRA_MODULE_TARGETS" recipe/build.sh "$TARGET" jdk "$OUT" "jvm-$TARGET"

stage=$(mktemp -d)
tar xzf "$OUT/jvm-$TARGET.tar.gz" -C "$stage"

# Native libraries of the extra modules, which the recipe doesn't copy for iOS: java.management's
# (OkHttp and coroutines reach it, e.g. through ManagementFactory).
static_libs=jdk/build/$TARGET-aarch64-zero-release/images/static-libs/lib
for lib in $EXTRA_NATIVE_LIBS; do
    [ -f "$static_libs/lib$lib.a" ] || { echo "::error::lib$lib.a wasn't built" >&2; ls "$static_libs" >&2; exit 1; }
    cp "$static_libs/lib$lib.a" "$stage/static/"
done
tar -czf "$OUT/jvm-$TARGET.tar.gz" -C "$stage" .

# What the app depends on, checked here rather than at launch
for required in static/libjvm.a static/libjava.a static/libffi.a static/libmanagement.a include/jni.h include/jni_md.h \
    lib/lib/tzdb.dat lib/lib/security/cacerts lib/modules/java.base/java/lang/Object.class \
    lib/modules/java.xml/javax/xml/parsers/DocumentBuilderFactory.class \
    lib/modules/jdk.zipfs/jdk/nio/zipfs/ZipFileSystemProvider.class lib/modules/jdk.charsets/module-info.class \
    lib/modules/jdk.localedata/module-info.class; do
    [ -e "$stage/$required" ] || { echo "::error::The runtime lacks $required" >&2; ls -R "$stage" | head -50; exit 1; }
done
du -sh "$stage"/static "$stage"/lib
rm -rf "$stage"
