#!/bin/bash
# One-time setup, on the maintainer's Mac: makes the certificate that signs
# every FOXNOTCH release and saves it as the RELEASE_CERTIFICATE secret of the
# GitHub repository. Running it again reuses the same certificate.
#
# Keep a private backup of the folder it makes. Installed copies only accept
# updates signed with this certificate, so losing it ends automatic updates.
set -euo pipefail

cd "$(dirname "$0")/.."
REPO=Tanish-o/foxnotch
FOLDER="$HOME/FOXNOTCH release signing"
CERTIFICATE="$FOLDER/FOXNOTCH-release.p12"

mkdir -p "$FOLDER"
chmod 700 "$FOLDER"
if [[ -e "$CERTIFICATE" ]]; then
  echo "› Using the existing certificate."
else
  scripts/make-signing-certificate.sh "$CERTIFICATE"
  echo "› Made the release certificate."
fi

if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
  base64 -i "$CERTIFICATE" | gh secret set RELEASE_CERTIFICATE --repo "$REPO"
  echo "› Saved it to GitHub."
else
  base64 -i "$CERTIFICATE" | pbcopy
  echo "› Copied it. On the page that opens, set Name to RELEASE_CERTIFICATE,"
  echo "  paste into Secret, and click Add secret. Don't paste it anywhere else."
  open "https://github.com/$REPO/settings/secrets/actions/new"
fi
echo "› Back up this folder somewhere private: $FOLDER"
