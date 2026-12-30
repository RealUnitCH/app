# DFX API certificate pinning

The app accepts a TLS connection to the DFX API hosts (`api.dfx.swiss` and the
DEV API, under `dev-api.dfx.swiss` and the earlier name `ApiConfig` still calls,
see CONTRIBUTING.md) only when the server chain leads to one of the pinned root
certificate authorities. Every other host keeps the platform trust store. The pinned host set is built from `ApiConfig` (every host it
calls) plus `dev-api.dfx.swiss`, so no other place names the earlier DEV host;
`test/packages/service/dfx/pinning/pinned_api_hosts_test.dart` checks it.

- Pins: [`lib/packages/service/dfx/pinning/api_certificate_pins.dart`](../lib/packages/service/dfx/pinning/api_certificate_pins.dart)
- Hosts: [`lib/packages/service/dfx/pinning/pinned_api_hosts.dart`](../lib/packages/service/dfx/pinning/pinned_api_hosts.dart)
  (app only; the probe below pins its own loopback host)
- Client: [`lib/packages/service/dfx/pinning/pinned_api_client.dart`](../lib/packages/service/dfx/pinning/pinned_api_client.dart),
  used by `RealUnitApiClient` for every request without an injected client.
- Tests: [`test/packages/service/dfx/pinning/pinned_api_client_test.dart`](../test/packages/service/dfx/pinning/pinned_api_client_test.dart)
  (local TLS server with throwaway certificates; the test needs `openssl` on the path):
  accepted chains (pinned root, pinned issuing CA, backup root, cross-signed
  root), refused chains (another CA, a root with the pinned name but another
  key, an incomplete chain), plain http, the trailing-dot host form and the
  redirects (into a pinned host, hop by hop, redirect limit, a 303 after a
  POST continued as a GET, other redirects of other methods returned, GET
  with `followRedirects` false, HEAD, a 3xx without `Location`, the `Cookie`
  and `Authorization` headers dropped on another host, scheme or port, and
  the `Host` header not carried).
- On-device test: [`integration_test/pinned_api_client_platform_test.dart`](../integration_test/pinned_api_client_platform_test.dart),
  run by `pinning-platform-tests.yaml`. Pull requests that touch the pinning
  run it on an Android emulator. The iOS simulator run takes longer than a pull
  request run may take, so it runs only on manual dispatch, for example after
  a change of the pin set or of the client: from the Actions page ("Run
  workflow") or with `gh workflow run pinning-platform-tests.yaml --ref <branch>`.
  GitHub offers that dispatch only once the workflow is on the default branch
  (`develop`); until then a pull request gets an iOS run only through a
  temporary `pull_request` trigger of the iOS job. The pull request that added
  the pinning (#1142) did that once: run
  [50468033707](https://github.com/RealUnitCH/app/actions/runs/50468033707) on
  head `bfdab6b4` passed all 8 tests of the on-device test in its first attempt
  (Xcode 16.4, build 16F6, iPhone 17 Pro simulator): the bundled roots load as
  PEM, a chain to the pinned root and to a pinned issuing CA is accepted, a
  chain with the pinned root cross-signed by another root is accepted through
  either root, a chain of another CA and a root with the pinned name but
  another key are refused, and a redirect from another host to the pinned
  host is pinned. The next commit restored the manual-only trigger and changed
  only the workflow and this file, not the pinning code. Both runs use the probe app
  [`tool/pinning_probe`](../tool/pinning_probe), which holds copies of the pins,
  of the client and of that test, so a run builds the probe and not the whole
  wallet. After a change to them run `bash tool/pinning_probe/sync.sh`; CI fails
  with `--check` while a copy differs. CI resolves the probe's `http` at the
  version of the app's `pubspec.lock` (`tool/pinning_probe/use-app-http.sh`).

## Behaviour

- The host check is case-insensitive and ignores trailing dots, so
  `api.dfx.swiss.` is pinned like `api.dfx.swiss`.
- Requests to a pinned host must use https. The client trusts only the pinned
  roots (no platform roots) and does not follow redirects. A chain that does
  not lead to a pinned root fails with the `HandshakeException` of the
  refused handshake, and plain http to a pinned host fails with a
  `HandshakeException` before anything is sent. Screens therefore show
  exactly what they show today for a failed TLS handshake; the refused host is
  only written to the developer log. There is no fallback to the platform
  trust store.
- Redirects of `AppStore.httpClient` never reach a pinned host unpinned. A
  pinned host's redirect is returned to
  the caller, not followed. For every other host the unpinned client does not
  follow redirects itself: `PinnedApiClient` follows the redirects `dart:io`
  follows, one hop at a time (up to the request's `maxRedirects`): those of
  GET and HEAD (301, 302, 303, 307, 308), and a 303 after a POST, which
  continues as a GET without the body, `Content-Type` and `Content-Length`.
  A hop to a pinned host goes through the pinned client, so it needs https
  and a pinned chain like any direct request. Credentials (`Authorization`,
  `Cookie`) are not carried to another origin (host, scheme or port), and the
  `Host` header is not carried. Every other redirect (for example a 307 after
  a POST, or any redirect of PUT, PATCH or DELETE) is returned to the caller,
  as `dart:io` returns it.
- Mainnet and testnet hosts use the same pin set.
- The certificates are passed as PEM. `SecurityContext.setTrustedCertificatesBytes`
  takes PEM (or PKCS12) on Android and iOS; raw DER is refused.

## Trust boundary

Pinned: every request of `AppStore.httpClient` (`RealUnitApiClient` without an
injected client) to a host in `pinnedApiHosts`. Not pinned, on purpose, because
they are not DFX API hosts and their operators choose and rotate their
certificate authorities without telling us:

- the OpenCryptoPay place list and photos (`api.opencryptopay.io`), which go
  through `AppStore.httpClient` to the unpinned client;
- the OpenFreeMap map style and tiles, loaded by the native map view;
- the WalletConnect relay and Verify (`WalletConnectHttpClient` and the relay
  socket of WalletKit);
- the crash-reporting service;
- the Sumsub identity SDK, a native SDK with its own network traffic;
- the legal documents (`api.realunit.app`, on testnet `dev.api.realunit.app`),
  read with `http.get` in `router_config.dart`, outside `AppStore.httpClient`;
- pages opened in the browser or the in-app web view.

## Dependency on the edge provider

Both API hosts are served through an edge provider (CDN) that issues and renews
their certificates itself. For its managed edge certificates (universal,
advanced, Total TLS and backup certificates) it uses Let's Encrypt, Google
Trust Services, SSL.com and Sectigo, and it may switch between them at any
renewal. The DigiCert roots are kept as well, because a certificate for the
API host has also been issued under DigiCert (GeoTrust). The pin set therefore holds the roots of all of these
authorities, not one issuing CA. Intermediates change often; any intermediate
under a pinned root is accepted.

The edge provider serves an ECDSA chain to clients that support it, which the
app's TLS stack does; zones on paid plans can also serve an RSA chain. Both
the ECDSA and the RSA roots of each authority are pinned, so either path works.

The authority alone does not decide it: the chain the server sends must contain
a pinned root (also cross-signed) or end at one. The chains with SSL.com
certificates that the edge provider served on 2026-12-30 (checked on
`example.com` and `cloudflare-dns.com`) contain `SSL.com TLS ECC Root CA 2022`,
cross-signed by an older root, and verify against the pin set. Earlier in 2026
the provider was reported to serve SSL.com chains whose intermediate
`SSL.com TLS Transit ECC CA R2` was issued directly by `AAA Certificate
Services`. That root is not pinned, so the app would refuse such a chain.

This still refuses certificates from every other authority, including CAs
installed by the user, a device administrator or a network operator.

## Pin set

Each entry holds the self-signed root certificate and the SHA-256 of its
SubjectPublicKeyInfo (base64). The tests check that each bundled certificate
is a self-signed root and still carries its pinned key.

| Root | Authority | Expires |
| --- | --- | --- |
| ISRG Root X1 | Let's Encrypt | 2035-06-04 |
| ISRG Root X2 | Let's Encrypt | 2040-09-17 |
| ISRG Root YE | Let's Encrypt | 2045-09-02 |
| ISRG Root YR | Let's Encrypt | 2045-09-02 |
| GTS Root R1 | Google Trust Services | 2036-06-22 |
| GTS Root R2 | Google Trust Services | 2036-06-22 |
| GTS Root R3 | Google Trust Services | 2036-06-22 |
| GTS Root R4 | Google Trust Services | 2036-06-22 |
| SSL.com TLS RSA Root CA 2022 | SSL.com | 2046-08-19 |
| SSL.com TLS ECC Root CA 2022 | SSL.com | 2046-08-19 |
| SSL.com Root Certification Authority RSA | SSL.com | 2041-02-12 |
| SSL.com Root Certification Authority ECC | SSL.com | 2041-02-12 |
| USERTrust RSA Certification Authority | Sectigo | 2038-01-18 |
| USERTrust ECC Certification Authority | Sectigo | 2038-01-18 |
| Sectigo Public Server Authentication Root R46 | Sectigo | 2046-03-21 |
| Sectigo Public Server Authentication Root E46 | Sectigo | 2046-03-21 |
| DigiCert Global Root CA | DigiCert | 2031-11-10 |
| DigiCert Global Root G2 | DigiCert | 2038-01-15 |
| DigiCert Global Root G3 | DigiCert | 2038-01-15 |

Sources: the certificate authorities' public repositories where available,
otherwise the Mozilla root store; fingerprints were compared between both.

## Recommended DNS setting (admin)

Add CAA records for both API hosts that allow only `letsencrypt.org`,
`pki.goog`, `sectigo.com` and `digicert.com`. This keeps other CAs from issuing
certificates for the hosts and makes a change of authority a deliberate step
that has to pass the rotation below. `ssl.com` is left out although its roots
are pinned, because not every chain served for it has led to a pinned root (see
above); allow it only after a check of the chain. An edge provider can add CAA
records for its own authorities, so check the records the DNS answers with.

## Reading the current chain

Set `DEV_API` to the DEV API host `ApiConfig` calls today.

```bash
for h in api.dfx.swiss "$DEV_API"; do
  echo | openssl s_client -connect $h:443 -servername $h -showcerts 2>/dev/null |
    sed -n '/BEGIN/,/END/p' > /tmp/$h-chain.pem
  openssl crl2pkcs7 -nocrl -certfile /tmp/$h-chain.pem |
    openssl pkcs7 -print_certs -noout | grep -E 'subject|issuer'
done
```

The issuer of the last certificate in the chain must be one of the roots in
the table, or the chain must contain one of them.

On 2026-12-19 and again on 2026-12-30 all three hosts served a Let's Encrypt ECDSA chain: leaf, `YE1`
or `YE2`, `Root YE` cross-signed by `ISRG Root X2`, and `ISRG Root X2`
cross-signed by `ISRG Root X1`. The chain contains `Root YE`
(`sCkq5UWXjg+7mKu9lMhhYF5bGLsy7VI/UNW3tccdR7w=`) and `ISRG Root X2`
(`diGVwiVYbubAI3RW4hB9xU8e/CH2GnkuvVFZE8zmgzI=`), both pinned, and its last
issuer `ISRG Root X1` is pinned as well. The tests cover this shape: a chain
that carries the pinned root cross-signed by another root is accepted through
either root. The host VM test, the Android emulator run of pull requests and
the recorded iOS simulator run (see above) cover it.

## Expiry

A pinned root that has expired no longer verifies, so a chain that leads only
to it is refused like a chain of another authority. The pin set holds several
roots per authority with different expiry dates (see the table), and the
current chain reaches three pinned roots. Remove or replace a root before it
expires, in a release that ships before the date, as the rotation below
describes.

## Rotation

Released app versions only know the roots they were built with. A server
certificate that does not chain to one of them locks those versions out of
the API, so the order below matters.

1. **Before** the API hosts use an authority or root that is not in the pin
   set (a new root of a pinned authority, a new authority of the edge
   provider, or a custom certificate), add its root certificate with its SPKI
   hash to `api_certificate_pins.dart`, keep the current entries, run the
   tests and release the app.
2. Wait until the versions without the new root are below the minimum version
   the API enforces (`GET /v1/realunit/client-policy`), or raise that minimum.
3. Only then switch the server certificate or the CAA records.
4. Remove a root only after no supported app version needs it, and at the
   latest when it expires (see the table).

Checks for the API operators:

- A renewal by the edge provider within the authorities above needs no app
  change as long as the served chain contains a pinned root or ends at one.
  Check it as in "Reading the current chain" after a change of the authority;
  if it does not, request a certificate of another pinned authority.
- Changing the edge provider, uploading a custom certificate from another
  authority, or a new root announced by one of the authorities is coordinated
  with the app team first (step 1).
- Review this file once a year and when the edge provider changes its list of
  certificate authorities.

If a pinned host is unreachable because of a pin mismatch, users see the
connection hint of the failing request; nothing is sent to the host.
