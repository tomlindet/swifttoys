#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="${1:-Screenshot Local Dev}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning | grep -q "\"${CERT_NAME}\""; then
    echo "Code signing identity \"${CERT_NAME}\" already exists and is valid."
    exit 0
fi

TMPDIR_WORK="$(mktemp -d)"
trap 'rm -rf "${TMPDIR_WORK}"' EXIT

cat > "${TMPDIR_WORK}/cert.cfg" <<EOF
[ req ]
default_bits       = 2048
distinguished_name = req_dn
x509_extensions    = v3_codesign
prompt             = no

[ req_dn ]
CN = ${CERT_NAME}

[ v3_codesign ]
basicConstraints       = critical, CA:FALSE
keyUsage               = critical, digitalSignature
extendedKeyUsage       = critical, codeSigning
subjectKeyIdentifier   = hash
authorityKeyIdentifier = keyid,issuer
EOF

echo "1/3 Generating 10-year self-signed code signing certificate \"${CERT_NAME}\"..."
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "${TMPDIR_WORK}/key.pem" \
    -out "${TMPDIR_WORK}/cert.pem" \
    -days 3650 \
    -config "${TMPDIR_WORK}/cert.cfg" 2>/dev/null

P12_PASS="screenshot-local-import"
/usr/bin/openssl pkcs12 -export \
    -out "${TMPDIR_WORK}/cert.p12" \
    -inkey "${TMPDIR_WORK}/key.pem" \
    -in "${TMPDIR_WORK}/cert.pem" \
    -passout "pass:${P12_PASS}" 2>/dev/null

echo "2/3 Importing certificate into your login keychain..."
security import "${TMPDIR_WORK}/cert.p12" \
    -k "${KEYCHAIN}" \
    -P "${P12_PASS}" \
    -T /usr/bin/codesign \
    -T /usr/bin/security

echo "3/3 Setting Code Signing trust (macOS will prompt for your login password)..."
security add-trusted-cert -p codeSign -k "${KEYCHAIN}" "${TMPDIR_WORK}/cert.pem"

echo ""
echo "Verifying code signing identity:"
security find-identity -v -p codesigning | grep "${CERT_NAME}" || {
    echo "Warning: Identity not yet listed as trusted. Open Keychain Access -> login -> Certificates -> \"${CERT_NAME}\" -> Trust -> Code Signing -> Always Trust."
    exit 1
}

echo ""
echo "Done! You can now run ./scripts/build-and-install.sh to sign with \"${CERT_NAME}\"."
