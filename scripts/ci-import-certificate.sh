#!/bin/bash
# For GitHub's runners only: puts a signing certificate (.p12) in a temporary
# keychain and trusts it, so xcodebuild can sign with it. Prints the identity.
#
# Usage: scripts/ci-import-certificate.sh <certificate.p12>
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true ]] || { echo "Only for GitHub Actions" >&2; exit 1; }

KEYCHAIN="$RUNNER_TEMP/release.keychain-db"
PASSWORD=$(uuidgen)
{
  security create-keychain -p "$PASSWORD" "$KEYCHAIN"
  security set-keychain-settings -lut 3600 "$KEYCHAIN"
  security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
  security import "$1" -k "$KEYCHAIN" -P foxnotch -f pkcs12 -T /usr/bin/codesign
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PASSWORD" "$KEYCHAIN"
  security list-keychains -d user -s "$KEYCHAIN" login.keychain-db
  security find-certificate -p "$KEYCHAIN" > "$RUNNER_TEMP/release.pem"
  sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$RUNNER_TEMP/release.pem"
} >/dev/null
security find-identity -v -p codesigning "$KEYCHAIN" | awk '/[0-9A-F]{40}/ {print $2; exit}'
