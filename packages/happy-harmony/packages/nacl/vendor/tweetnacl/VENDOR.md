# TweetNaCl 20140427

Public-domain source: https://tweetnacl.cr.yp.to/20140427/tweetnacl.c (compared directly 2026-12-18).
Upstream SHA-256: `02e65bc3013ff2168983365e55906bc783c4c7e0a60d8100f17bb303a17175c4`.
No libsodium, BouncyCastle, or third-party Harmony port is used.

Local changes from upstream:

- Keep Salsa20/Poly1305 words explicitly `uint32_t`. Use multiplication for two
  signed shifts (a negative carry must not trigger C undefined behavior), signed
  constants for the Ed25519 scalar reduction, and appropriately typed loop counters.
- Remove the RNG-dependent upstream keypair functions. Ed25519 accepts the seed
  explicitly; the bridge uses the OS CSPRNG for random X25519 secret keys. The
  previous vendored zero-filled `randombytes` stub is gone.
- Reject noncanonical Ed25519 scalars and noncanonical or small-order encoded
  verification points before invoking the upstream verification equation.

The bridge handles NaCl's internal zero padding and rejects all-zero X25519
agreements before HSalsa20. Internal TweetNaCl C symbols are not the HAR API.
