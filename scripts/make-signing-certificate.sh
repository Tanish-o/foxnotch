#!/bin/bash
# Makes a self-signed code-signing certificate and its private key.
#
# Usage: scripts/make-signing-certificate.sh <output.p12>
#
# The file's password is always "foxnotch": the format needs one, but the
# file itself is what must be kept private.
set -euo pipefail

OUT="$1"
[[ -e "$OUT" ]] && { echo "$OUT already exists"; exit 1; }
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
umask 077

cat > "$WORK/config" <<'CONFIG'
[req]
distinguished_name = name
x509_extensions = extensions
prompt = no
[name]
CN = FOXNOTCH Release
[extensions]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONFIG

# macOS's own openssl: the keychain can't read files made by newer versions.
/usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 7300 -config "$WORK/config" \
  -keyout "$WORK/key.pem" -out "$WORK/certificate.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -name "FOXNOTCH Release" -passout pass:foxnotch \
  -inkey "$WORK/key.pem" -in "$WORK/certificate.pem" -out "$OUT"
