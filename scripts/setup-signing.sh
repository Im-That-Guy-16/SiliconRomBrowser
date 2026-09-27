#!/bin/zsh
# Creates a local code signing identity for Game Browser, kept in its own keychain.
#
# macOS remembers permissions (Accessibility, Bluetooth) against an app's signature. Ad-hoc signatures change on every
# build, so each rebuild would need permissions granting again. A fixed self-signed certificate keeps them.
# The certificate is only for this Mac; it isn't trusted by Gatekeeper and can't be used to distribute the app.
set -euo pipefail

NAME="Game Browser Local Signing"
KEYCHAIN="$HOME/Library/Keychains/gamebrowser-signing.keychain-db"
PASSWORD="gamebrowser-local" # Protects only this keychain, which holds only the self-signed certificate.

if [[ -f "$KEYCHAIN" ]]; then
    echo "Signing keychain already exists: $KEYCHAIN"
else
    WORK="$(mktemp -d)"
    trap 'rm -rf "$WORK"' EXIT
    cat > "$WORK/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF
    openssl req -x509 -newkey rsa:2048 -nodes -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -days 3650 -config "$WORK/cert.cnf" 2>/dev/null
    openssl pkcs12 -export -legacy -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -out "$WORK/identity.p12" -passout "pass:$PASSWORD" -name "$NAME" 2>/dev/null
    security create-keychain -p "$PASSWORD" "$KEYCHAIN"
    security set-keychain-settings "$KEYCHAIN" # no auto-lock
    security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
    security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASSWORD" -T /usr/bin/codesign >/dev/null
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PASSWORD" "$KEYCHAIN" >/dev/null
    echo "Created $NAME in $KEYCHAIN"
fi

# codesign only finds identities in keychains on the search list.
if ! security list-keychains -d user | grep -q "gamebrowser-signing"; then
    security list-keychains -d user -s $(security list-keychains -d user | tr -d '"') "$KEYCHAIN"
fi
security find-identity -p codesigning "$KEYCHAIN" | grep "$NAME"
