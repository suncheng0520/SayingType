#!/usr/bin/env bash
# Creates a stable self-signed code-signing identity for local development.
#
# Why this matters more than it looks: macOS keys Accessibility and Microphone grants to the
# signing identity. An ad-hoc signature (`codesign --sign -`) produces a different identity
# on every build, so every rebuild silently drops the permissions the user granted, and the
# app then fails to type or to listen with nothing in the interface to explain why. One
# stable identity makes the grant survive rebuilds.
#
#   ./Scripts/make-signing-cert.sh --check    # report what identities exist
#   ./Scripts/make-signing-cert.sh            # create one named "Dictation Dev"
#
# Then build with:
#   CODESIGN_IDENTITY="Dictation Dev" ./Scripts/make-app.sh
#
# This is for development only. Distribution needs a Developer ID certificate from Apple and
# notarisation; a self-signed identity will not pass Gatekeeper on anyone else's Mac.
set -euo pipefail

NAME="${SIGNING_IDENTITY_NAME:-Dictation Dev}"

if [ "${1:-}" = "--check" ]; then
    echo "code-signing identities visible to codesign:"
    security find-identity -v -p codesigning || true
    exit 0
fi

if security find-identity -v -p codesigning | grep -q "$NAME"; then
    echo "\"$NAME\" already exists; nothing to do"
    exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/ext.cnf" <<CNF
[ req ]
distinguished_name = dn
prompt = no
x509_extensions = v3

[ dn ]
CN = $NAME

[ v3 ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF

echo "generating a self-signed code-signing certificate for \"$NAME\""
openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" \
    -days 3650 -config "$WORK/ext.cnf" 2>/dev/null

openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -out "$WORK/identity.p12" -passout pass: -name "$NAME" 2>/dev/null

cat <<NOTE

The certificate is ready at:
    $WORK/identity.p12

The remaining two steps touch your keychain, so macOS will ask for your password. Run them
yourself rather than having a script do it silently:

    security import "$WORK/identity.p12" -k ~/Library/Keychains/login.keychain-db \\
        -P "" -T /usr/bin/codesign
    security add-trusted-cert -d -r trustRoot \\
        -k ~/Library/Keychains/login.keychain-db "$WORK/cert.pem"

The temporary directory is removed when this script exits, so copy the files out first if
you want to run the commands later:

    cp "$WORK/identity.p12" "$WORK/cert.pem" ~/Desktop/

Then check it took:

    ./Scripts/make-signing-cert.sh --check

NOTE
