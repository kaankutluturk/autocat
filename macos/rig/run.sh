#!/bin/bash
# Tests loader, control socket and tapping in the game's own Mono with stub game types.
# Does not start Bongo Cat.
# usage: rig/run.sh <BongoCat.app> [attach]     ARCH=x86_64 runs the Intel half under Rosetta
# "attach" loads into the running stand-in instead and asks for your password.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."
game="$1"
mode="${2:-insert}"
managed="$game/Contents/Resources/Data/Managed"
dotnet="${DOTNET:-dotnet}"
sdk="$("$dotnet" --list-sdks | tail -1 | sed -E 's/^([^ ]+) \[(.*)\]$/\2\/\1/')"
work="$(mktemp -d)"
pid=""
trap '[ -z "$pid" ] || kill $pid 2>/dev/null || true; rm -rf "$work"' EXIT
resources="$root/bin/AutoCat.app/Contents/Resources"
stubs="$work/stubs"
mkdir -p "$stubs" "$work/logs" "$work/BongoCat.app/Contents/MacOS"
csc() {
  "$dotnet" exec "$sdk/Roslyn/bincore/csc.dll" /nologo /noconfig /nostdlib+ /target:library \
    /nowarn:0649,0169,0414,0660,0661 "/reference:$work/mscorlib.dll" \
    "/reference:$managed/System.dll" "/reference:$managed/System.Core.dll" "$@"
}
LC_ALL=C perl -pe 's/RuntimeCompatibilityAttribute/RuntimeCompatibilitXAttribute/g' "$managed/mscorlib.dll" > "$work/mscorlib.dll"
( csc "/out:$stubs/UnityEngine.CoreModule.dll" "$root/experiments/pawpass/UnityFixture.cs"
  csc "/out:$stubs/Assembly-CSharp.dll" "/reference:$stubs/UnityEngine.CoreModule.dll" "$here/Rig.cs" ) & a=$!
clang -arch "${ARCH:-$(uname -m)}" -O1 "$here/host.c" -o "$work/BongoCat.app/Contents/MacOS/BongoCat" & b=$!
swiftc -swift-version 5 "$root/macos/app/Core.swift" "$here/client.swift" -o "$work/client" & c=$!
wait $a
wait $b
wait $c
target=("$work/BongoCat.app/Contents/MacOS/BongoCat" \
  "$game/Contents/Frameworks/libmonobdwgc-2.0.dylib" "$managed" "$stubs")
if [ "$mode" = attach ]; then
  "${target[@]}" 60 > "$work/game.txt" 2>&1 & pid=$!
  sleep 1
  command="'$resources/autocat-attach' $pid '$resources/autocat-loader.dylib'"
  osascript -e "do shell script \"$command\" with administrator privileges"
else
  DYLD_INSERT_LIBRARIES="$resources/autocat-loader.dylib" "${target[@]}" 12 > "$work/game.txt" 2>&1 & pid=$!
fi
"$work/client" $pid 4 "$work/logs" || true
if [ "$mode" = attach ]; then kill $pid 2>/dev/null || true; fi
wait $pid || true
pid=""
cat "$work/game.txt"
echo "log:"
cat "$work/logs"/*.log 2>/dev/null | cut -c1-200 | head -20
