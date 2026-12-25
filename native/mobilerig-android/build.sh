#!/bin/bash
# Builds mobilerig-android.jar, the Kotlin program adb starts on a real Android phone, with the Android SDK, Java and
# a Kotlin compiler (Android Studio has one). Exit 3 when one is missing: the app then builds without it and shows no
# real Android phone. `build.sh test` runs its tests on this Mac instead.
set -euo pipefail
cd "$(dirname "$0")"

for sdk in "${ANDROID_HOME:-}" "$HOME/Library/Android/sdk" /opt/homebrew/share/android-commandlinetools; do
  [ -n "$sdk" ] || continue
  platform="$(ls -d "$sdk"/platforms/android-*/android.jar 2>/dev/null | sort -V | tail -1 || true)"
  r8="$(ls "$sdk"/build-tools/*/lib/d8.jar 2>/dev/null | sort -V | tail -1 || true)"
  [ -n "$platform" ] && [ -n "$r8" ] && break
done
[ -n "${platform:-}" ] && [ -n "${r8:-}" ] || { echo "no Android SDK with a platform and build-tools" >&2; exit 3; }

studio="/Applications/Android Studio.app/Contents"
for java in "${JAVA_HOME:-}" "$(/usr/libexec/java_home 2>/dev/null || true)" /opt/homebrew/opt/openjdk@21 "$studio/jbr/Contents/Home"; do
  [ -n "$java" ] && [ -x "$java/bin/java" ] && break
  java=""
done
[ -n "$java" ] || { echo "no Java" >&2; exit 3; }

for kotlin in "${KOTLIN_HOME:-}" /opt/homebrew/opt/kotlin/libexec "$studio/plugins/Kotlin/kotlinc"; do
  [ -n "$kotlin" ] && [ -f "$kotlin/lib/kotlin-compiler.jar" ] && break
  kotlin=""
done
[ -n "$kotlin" ] || { echo "no Kotlin compiler: install Android Studio, or 'brew install kotlin'" >&2; exit 3; }

out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
compile() { # <to> <sources...>
  local to="$1"; shift
  JAVA_HOME="$java" bash "$kotlin/bin/kotlinc" "$@" -Werror -jvm-target 11 -no-reflect -cp "$platform" -d "$to" \
    -Xno-param-assertions -Xno-call-assertions -Xno-receiver-assertions
}

if [ "${1:-}" = test ]; then
  compile "$out/test.jar" src test
  "$java/bin/java" -cp "$out/test.jar:$kotlin/lib/kotlin-stdlib.jar:$platform" io.github.mks01.mobilerig.TestKt
  exit
fi

mkdir -p dist
compile "$out/classes.jar" src
"$java/bin/java" -cp "$r8" com.android.tools.r8.R8 --release --min-api 30 --lib "$platform" --pg-conf keep.pro \
  --output "$out/out.jar" "$out/classes.jar" "$kotlin/lib/kotlin-stdlib.jar"
mv "$out/out.jar" dist/mobilerig-android.jar
