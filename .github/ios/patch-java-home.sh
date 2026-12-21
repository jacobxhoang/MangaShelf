#!/bin/bash
# From Nobuyomi (https://github.com/Shojoian/Nobu/.github/ios/patch-java-home.sh), MPL-2.0.
# Lets the iOS VM take java.home from JAVA_HOME, as the Android port already does.
#
#   .github/ios/patch-java-home.sh <OpenJDK checkout>
#
# By default the iOS VM uses <executable dir>/lib, inside the app bundle, where its ~12,000 class
# files make the app slow to install and crash some on-device signers (LiveContainer). The app
# instead ships them as one archive and unpacks it into its Library folder on first launch, then sets
# JAVA_HOME. Run after openjdk-mobile.patch is applied; safe to run twice.
set -euo pipefail

file="${1:?OpenJDK checkout}/src/hotspot/os/bsd/os_bsd.cpp"
marker='Nobuyomi: java.home from JAVA_HOME'
grep -q "$marker" "$file" && exit 0

# openjdk-mobile.patch leaves "#endif" right before the Apple build's set_java_home; that pair
# occurs once.
perl -0pi -e '
  s{(#endif\n)(    Arguments::set_java_home\(buf\);)}{$1#ifdef __IOS__
    // Nobuyomi: java.home from JAVA_HOME when set, so an app can keep it outside its bundle.
    {
      const char* app_java_home = ::getenv("JAVA_HOME");
      if (app_java_home != nullptr && app_java_home[0] != 0 && strlen(app_java_home) < bufsize) {
        strcpy(buf, app_java_home);
      }
    }
#endif
$2}
' "$file"

grep -q "$marker" "$file" || { echo "Couldn't patch $file: the expected code wasn't found" >&2; exit 1; }
echo "Patched $file to honour JAVA_HOME on iOS"
