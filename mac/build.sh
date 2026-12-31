#!/bin/zsh
# Собирает dist/PocketSpan.app и подписывает локальным сертификатом.
# Ключ подписи лежит вне проекта, в отдельной связке ключей.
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

swift build -c release --product PocketSpan
APP="dist/PocketSpan.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
cp .build/release/PocketSpan "$APP/Contents/MacOS/PocketSpan"
cp Info.plist "$APP/Contents/Info.plist"
# codesign видит только связки из общего списка: добавляем свою и сразу возвращаем список как был.
OLD=("${(@f)$(security list-keychains -d user | sed -E 's/^ *"(.*)"$/\1/')}")
restore() { security list-keychains -d user -s "${OLD[@]}"; }
trap restore EXIT
security list-keychains -d user -s "${OLD[@]}" "$KC"
codesign --force --options runtime --keychain "$KC" --sign "$HASH" "$APP"
codesign --verify --strict "$APP"
echo "Готово: mac/$APP"
