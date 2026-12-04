# DFX API certificate pinning

The app accepts a TLS connection to the DFX API hosts (`api.dfx.swiss` and
`dev.api.dfx.swiss`) only when the server chain leads to one of the pinned
certificate authorities. Every other host keeps the platform trust store.

- Pins and hosts: [`lib/packages/service/dfx/pinning/api_certificate_pins.dart`](../lib/packages/service/dfx/pinning/api_certificate_pins.dart)
- Client: [`lib/packages/service/dfx/pinning/pinned_api_client.dart`](../lib/packages/service/dfx/pinning/pinned_api_client.dart),
  used by `RealUnitApiClient` for every request without an injected client.
- Tests: [`test/packages/service/dfx/pinning/pinned_api_client_test.dart`](../test/packages/service/dfx/pinning/pinned_api_client_test.dart)
  (local TLS server with throwaway certificates; the test needs `openssl` on the path).

## Behaviour

- Requests to a pinned host must use https. The client trusts only the pinned
  certificates (no platform roots), does not follow redirects and throws
  `ApiCertificatePinException` when the handshake fails. There is no fallback
  to the platform trust store.
- Mainnet and testnet hosts use the same pin set.

## Pin set

Each entry holds the certificate and the SHA-256 of its SubjectPublicKeyInfo
(base64). The test checks that each bundled certificate still carries its
pinned key.

| Certificate | Role |
| --- | --- |
| Let's Encrypt YE1 | issuing CA in use (December 2026) |
| Let's Encrypt YE2, YE3 | backup issuing CAs under the same root |
| ISRG Root YE | backup root of the issuing CAs |
| ISRG Root X2 | backup root (ECDSA hierarchy) |
| ISRG Root X1 | backup root (RSA hierarchy) |

The roots are pinned as backup keys so that a change of the issuing CA within
these hierarchies does not break the app.

## Reading the current chain

```bash
for h in api.dfx.swiss dev.api.dfx.swiss; do
  echo | openssl s_client -connect $h:443 -servername $h -showcerts 2>/dev/null |
    awk '/BEGIN CERT/{c++} c>1' | sed -n '/BEGIN/,/END/p' > /tmp/$h-cas.pem
  # SPKI SHA-256 of each CA certificate in the chain
  csplit -s -z -f /tmp/$h-ca- /tmp/$h-cas.pem '/BEGIN CERT/' '{*}'
  for f in /tmp/$h-ca-*; do
    openssl x509 -in $f -noout -subject
    openssl x509 -in $f -pubkey -noout | openssl pkey -pubin -outform der |
      openssl dgst -sha256 -binary | base64
  done
done
```

## Rotation

Released app versions only know the pins they were built with. A server
certificate that does not chain to one of them locks those versions out of
the API, so the order below matters.

1. **Before** the API hosts move to a certificate authority or root that is
   not in the pin set, add its certificate (with its SPKI hash) to
   `api_certificate_pins.dart`, keep the current entries, run the tests and
   release the app.
2. Wait until the versions without the new pin are below the minimum version
   the API enforces (`GET /v1/realunit/client-policy`), or raise that minimum.
3. Only then switch the server certificate.
4. Remove a pin only after no supported app version needs it.

Checks for the API operators:

- Renewals of the server certificate that stay with the pinned authorities
  need no app change.
- Any change of certificate provider, issuing hierarchy or certificate
  profile is coordinated with the app team before it goes live.
- Review this file when a pinned authority certificate approaches its expiry
  date (the earliest is listed by `openssl x509 -enddate` on the entries).

If a pinned host is unreachable because of a pin mismatch, users see the
connection error of the failing request; nothing is sent to the host.
