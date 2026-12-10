#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
SIGNING_IDENTITY="WeChatCapture Local Code Signing"
LOGIN_KEYCHAIN="$(security default-keychain -d user | tr -d '"')"
KEY_FILE="$PROJECT_DIR/.build/WeChatCaptureSigning.key.pem"
CERT_FILE="$PROJECT_DIR/.build/WeChatCaptureSigning.cert.pem"
P12_FILE="$PROJECT_DIR/.build/WeChatCaptureSigning.identity.p12"

if security find-identity -v -p codesigning "$LOGIN_KEYCHAIN" | grep -Fq "\"$SIGNING_IDENTITY\""; then
    echo "稳定签名身份已存在：$SIGNING_IDENTITY"
    exit 0
fi

mkdir -p "$PROJECT_DIR/.build"
SIGNING_PASSWORD="$(openssl rand -hex 24)"

openssl req -x509 -newkey rsa:3072 -sha256 -days 3650 -nodes \
    -subj "/CN=$SIGNING_IDENTITY/O=Local Development/OU=Code Signing" \
    -addext "basicConstraints=critical,CA:FALSE" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=codeSigning" \
    -keyout "$KEY_FILE" -out "$CERT_FILE"

openssl pkcs12 -export -legacy -inkey "$KEY_FILE" -in "$CERT_FILE" \
    -name "$SIGNING_IDENTITY" -passout "pass:$SIGNING_PASSWORD" -out "$P12_FILE"

security import "$P12_FILE" -k "$LOGIN_KEYCHAIN" -P "$SIGNING_PASSWORD" \
    -x -T /usr/bin/codesign
security add-trusted-cert -r trustRoot -p codeSign -k "$LOGIN_KEYCHAIN" "$CERT_FILE"

# These exact files contain the temporary private-key material used for import.
/bin/unlink "$KEY_FILE"
/bin/unlink "$CERT_FILE"
/bin/unlink "$P12_FILE"

echo "已创建稳定签名身份：$SIGNING_IDENTITY"
