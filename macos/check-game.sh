#!/bin/bash
# Checks the compiled component against an installed game without starting it.
# usage: check-game.sh <BongoCat.app> <component.dll>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
dotnet="${DOTNET:-dotnet}"
sdk="$("$dotnet" --list-sdks | tail -1 | sed -E 's/^([^ ]+) \[(.*)\]$/\2\/\1/')"
version="$("$dotnet" --list-runtimes | awk '/^Microsoft.NETCore.App /{v=$2} END{print v}')"
runtime="$(dirname "$(dirname "$sdk")")/shared/Microsoft.NETCore.App/$version"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
references=()
for dll in "$runtime"/System*.dll "$runtime"/mscorlib.dll "$runtime"/netstandard.dll; do
  references+=("/reference:$dll")
done
"$dotnet" exec "$sdk/Roslyn/bincore/csc.dll" /nologo /nostdlib+ /noconfig "/out:$work/compat.dll" \
  "${references[@]}" "$here/compat/Compat.cs"
framework="{\"name\":\"Microsoft.NETCore.App\",\"version\":\"$version\"}"
echo "{\"runtimeOptions\":{\"framework\":$framework}}" > "$work/compat.runtimeconfig.json"
"$dotnet" exec "$work/compat.dll" "$1/Contents/Resources/Data/Managed" "$2"
