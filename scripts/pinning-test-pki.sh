#!/usr/bin/env bash
# Creates throwaway certificate authorities and `localhost` server certificates
# for the on-device pinning test (integration_test/pinned_api_client_platform_test.dart)
# and writes them as a `--dart-define-from-file` JSON file:
#
#   scripts/pinning-test-pki.sh build/pinning-test-pki.json
#
# The keys exist only for one CI run; they are not committed anywhere.
set -euo pipefail

out="${1:?usage: $0 <output.json>}"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT

# The chain is built like a public one, because the iOS platform verifier is
# stricter than BoringSSL: every certificate carries key identifiers, and each
# validity period lies within its issuer's (root 4 days, issuer 3, leaf 2).
printf 'basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash\n' > "$dir/root.ext"
printf 'basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid:always\n' > "$dir/ca.ext"
printf 'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=serverAuth\nsubjectAltName=DNS:localhost,IP:127.0.0.1\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid:always\n' > "$dir/leaf.ext"

key_and_csr() {
  openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
    -keyout "$dir/$1.key" -out "$dir/$1.csr" -subj "/CN=$2" 2>/dev/null
}

root() {
  key_and_csr "$1" "$2"
  openssl x509 -req -in "$dir/$1.csr" -signkey "$dir/$1.key" \
    -out "$dir/$1.pem" -days 4 -extfile "$dir/root.ext" 2>/dev/null
}

issue() {
  key_and_csr "$1" "$2"
  openssl x509 -req -in "$dir/$1.csr" -CA "$dir/$3.pem" -CAkey "$dir/$3.key" -CAcreateserial \
    -out "$dir/$1.pem" -days "$5" -extfile "$dir/$4" 2>/dev/null
}

root pinned-root 'Pinning Test Root'
issue pinned-issuer 'Pinning Test Issuer' pinned-root ca.ext 3
issue pinned-leaf localhost pinned-issuer leaf.ext 2
root other-root 'Pinning Test Other Root'
issue other-leaf localhost other-root leaf.ext 2
# The pinned root's key and name, issued by the other root: the shape of the
# live API chain, which carries its pinned root cross-signed by an older root.
openssl req -new -key "$dir/pinned-root.key" -out "$dir/pinned-root-cross.csr" \
  -subj '/CN=Pinning Test Root' 2>/dev/null
openssl x509 -req -in "$dir/pinned-root-cross.csr" -CA "$dir/other-root.pem" -CAkey "$dir/other-root.key" \
  -CAcreateserial -out "$dir/pinned-root-cross.pem" -days 3 -extfile "$dir/ca.ext" 2>/dev/null
# Same name as the pinned root, another key.
root forged-root 'Pinning Test Root'
issue forged-leaf localhost forged-root leaf.ext 2

# Every key is a PEM; the JSON value is base64 so the define survives the
# native build settings unchanged.
mkdir -p "$(dirname "$out")"
python3 - "$dir" "$out" <<'PY'
import base64, json, pathlib, sys
d = pathlib.Path(sys.argv[1])
read = lambda n: (d / n).read_text()
pki = {
    'pinnedRoot': read('pinned-root.pem'),
    'pinnedIssuer': read('pinned-issuer.pem'),
    'pinnedChain': read('pinned-leaf.pem') + read('pinned-issuer.pem'),
    'pinnedKey': read('pinned-leaf.key'),
    'otherRoot': read('other-root.pem'),
    'otherChain': read('other-leaf.pem'),
    'otherKey': read('other-leaf.key'),
    'crossChain': read('pinned-leaf.pem') + read('pinned-issuer.pem') + read('pinned-root-cross.pem'),
    'forgedChain': read('forged-leaf.pem') + read('forged-root.pem'),
    'forgedKey': read('forged-leaf.key'),
}
encoded = base64.b64encode(json.dumps(pki).encode()).decode()
pathlib.Path(sys.argv[2]).write_text(json.dumps({'PINNING_TEST_PKI': encoded}))
PY
echo "wrote $out"
