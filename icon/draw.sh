#!/bin/zsh
# Redraws the pictures inside AppIcon.icon.
set -e
cd "${0:A:h}"
tool="$(mktemp -d)/draw"
swiftc -parse-as-library draw.swift ../Sources/SketchUI/Rough.swift -o "$tool"
mkdir -p AppIcon.icon/Assets
"$tool" AppIcon.icon/Assets
rm -r "${tool:h}"
