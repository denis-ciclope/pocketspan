#!/bin/bash
# Builds build/pocketspan-helper.jar. Needs JDK 17 and the Android SDK.
set -euo pipefail
cd "$(dirname "$0")"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
TOOLS="$SDK/build-tools/36.0.0"
LIB="$SDK/platforms/android-37.1/android.jar"
JAVA_HOME="${JAVA_HOME:-$HOME/Library/Java/JavaVirtualMachines/temurin-17.jdk/Contents/Home}"
export JAVA_HOME
W=$(mktemp -d)
mkdir -p build "$W/gen" "$W/classes"
"$TOOLS/aidl" -o"$W/gen" -Iaidl aidl/android/content/IOnPrimaryClipChangedListener.aidl
"$JAVA_HOME/bin/javac" -nowarn -Xlint:-options --release 17 -cp "$LIB" -d "$W/classes" \
  $(find "$W/gen" src -name '*.java')
# The listener interface already exists on the phone, but its Stub is taken from the jar's own copy.
"$TOOLS/d8" --release --min-api 34 --lib "$LIB" --output build/pocketspan-helper.jar $(find "$W/classes" -name '*.class')
echo "Done: clipboard-helper/build/pocketspan-helper.jar"
