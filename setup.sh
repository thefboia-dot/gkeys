#!/bin/bash
# Usage: ./setup.sh [your.bundle.prefix]     e.g. ./setup.sh com.zac
set -e
cd "$(dirname "$0")"
PREFIX="${1:-com.$(whoami | tr -cd 'a-z0-9')}"
if ! command -v xcodegen >/dev/null; then
  command -v brew >/dev/null || { echo "Install Homebrew first: https://brew.sh  then re-run."; exit 1; }
  brew install xcodegen
fi
sed "s/__PREFIX__/$PREFIX/g" project.template.yml > project.yml
xcodegen generate
echo "Opening Xcode project (bundle prefix: $PREFIX)…"
open GKeys.xcodeproj
