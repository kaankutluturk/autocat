#!/bin/bash
# Compiles the in-game component against an installed Mac copy of Bongo Cat.
# usage: build-bridge.sh <BongoCat.app> <output.dll>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$here/.."
managed="$1/Contents/Resources/Data/Managed"
out="$2"
dotnet="${DOTNET:-dotnet}"
sdk="$("$dotnet" --list-sdks | tail -1 | sed -E 's/^([^ ]+) \[(.*)\]$/\2\/\1/')"
refs="$(mktemp -d)"
trap 'rm -rf "$refs"' EXIT
# A reference-only copy hides a trimmed compiler attribute, as build.ps1 does. Game files are not edited.
LC_ALL=C perl -pe 's/RuntimeCompatibilityAttribute/RuntimeCompatibilitXAttribute/g' "$managed/mscorlib.dll" > "$refs/mscorlib.dll"
"$dotnet" exec "$sdk/Roslyn/bincore/csc.dll" /nologo /noconfig /nostdlib+ \
  /optimize+ /deterministic+ /langversion:7.3 \
  /nowarn:1701,1702,0436 "/define:AUTOCAT_GAME;AUTOCAT_RELEASE;AUTOCAT_MAC" /target:library "/out:$out" \
  "/reference:$refs/mscorlib.dll" "/reference:$managed/System.dll" "/reference:$managed/System.Core.dll" \
  "/reference:$managed/UnityEngine.CoreModule.dll" \
  "$root/bridge/Bridge.cs" "$root/bridge/PawPassClaim.cs" "$root/bridge/BufferedLog.cs" \
  "$root/bridge/WorkerDiagnostics.cs" "$root/bridge/RuntimeInfo.cs" "$root/shared/Diagnostics.cs"
