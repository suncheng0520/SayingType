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
# Not a secret. It protects a throwaway local development key for the few minutes between
# export and import, and it exists only because macOS rejects a PKCS#12 with no password.
P12_PASSWORD="sayingtype"

if [ "${1:-}" = "--check" ]; then
    echo "code-signing identities visible to codesign:"
    security find-identity -v -p codesigning || true
    exit 0
fi

if security find-identity -v -p codesigning | grep -q "$NAME"; then
    echo "\"$NAME\" already exists; nothing to do"
    exit 0
fi

# Deliberately not a temporary directory. The last two steps have to be run by hand because
# they prompt for a keychain password, and a trap that deleted these files on exit would
# destroy them before the person had a chance to run those commands. `build/` is git-ignored.
WORK="build/signing"
mkdir -p "$WORK"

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

# Both flags here are load-bearing, and the obvious form of this command does not work.
# OpenSSL 3 defaults to a MAC algorithm that Apple's Security framework will not verify, so
# without -legacy the import fails with "MAC verification failed during PKCS12 import (wrong
# password?)" — which names the wrong cause and sends you looking at the password. An empty
# password fails the same way even with -legacy, so the password has to be a real one.
openssl pkcs12 -export -legacy -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -out "$WORK/identity.p12" -passout "pass:$P12_PASSWORD" -name "$NAME" 2>/dev/null

cat <<NOTE

The certificate is ready at:
    $WORK/identity.p12

The remaining two steps touch your keychain, so macOS will ask for your password. Run them
yourself rather than having a script do it silently:

    security import "$WORK/identity.p12" -k ~/Library/Keychains/login.keychain-db \\
        -P "$P12_PASSWORD" -T /usr/bin/codesign
    security add-trusted-cert -d -r trustRoot \\
        -k ~/Library/Keychains/login.keychain-db "$WORK/cert.pem"

These files are kept at $WORK, so the two commands above can be run whenever you like.
Delete the directory once the identity is in your keychain; it holds a private key.

Then rebuild, and the grant will survive every later build:

    CODESIGN_IDENTITY="$NAME" ./Scripts/make-app.sh

Then check it took:

    ./Scripts/make-signing-cert.sh --check

NOTE
