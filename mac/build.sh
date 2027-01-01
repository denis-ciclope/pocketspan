#!/bin/zsh
# Builds dist/PocketSpan.app and signs it with a local certificate.
# The signing key lives outside the project, in its own keychain.
# For a release that also runs on Intel: ARCHS="arm64 x86_64" mac/build.sh
set -euo pipefail
cd "${0:A:h}"
DIR="$HOME/Library/Application Support/PocketSpan-dev"
KC="$DIR/signing.keychain-db"
if [[ ! -f "$KC" ]]; then
  mkdir -p "$DIR"; chmod 700 "$DIR"
  T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
  umask 077
  openssl rand -hex 24 > "$DIR/keychain-password"
  PW=$(<"$DIR/keychain-password")
  cat > "$T/c.cnf" <<'C'
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=PocketSpan Local Signing
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
C
  openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$T/c.cnf" -keyout "$T/k.pem" -out "$T/c.pem" 2>/dev/null
  openssl pkcs12 -export -inkey "$T/k.pem" -in "$T/c.pem" -out "$T/s.p12" -passout "file:$DIR/keychain-password"
  security create-keychain -p "$PW" "$KC"
  security import "$T/s.p12" -k "$KC" -P "$PW" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple: -s -k "$PW" "$KC" >/dev/null
fi
security unlock-keychain -p "$(<"$DIR/keychain-password")" "$KC"
HASH=$(security find-certificate -c "PocketSpan Local Signing" -Z "$KC" | awk '/SHA-1/{print $NF}')

../clipboard-helper/build.sh
BINS=()
for A in ${=ARCHS:-$(uname -m)}; do
  swift build -c release --product PocketSpan --triple "$A-apple-macosx14.0"
  BINS+=(".build/$A-apple-macosx/release/PocketSpan")
done
APP="dist/PocketSpan.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
cp -R Resources "$APP/Contents/Resources"
cp ../clipboard-helper/build/pocketspan-helper.jar "$APP/Contents/Resources/"
lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/PocketSpan"
strip -S "$APP/Contents/MacOS/PocketSpan" # debug info holds paths of this computer
cp Info.plist "$APP/Contents/Info.plist"
# codesign only looks in the search list: add our keychain and put the list back right after.
OLD=("${(@f)$(security list-keychains -d user | sed -E 's/^ *"(.*)"$/\1/')}")
restore() { security list-keychains -d user -s "${OLD[@]}"; }
trap restore EXIT
security list-keychains -d user -s "${OLD[@]}" "$KC"
codesign --force --options runtime --keychain "$KC" --sign "$HASH" "$APP"
codesign --verify --strict "$APP"
echo "Done: mac/$APP"
