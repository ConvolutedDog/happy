#ifndef HAPPY_TWEETNACL_H
#define HAPPY_TWEETNACL_H

/* Public signatures of TweetNaCl 20140427; only the low-level primitives. */
typedef unsigned char u8;
typedef unsigned long long u64;
int crypto_verify_16(const u8 *, const u8 *);
int crypto_verify_32(const u8 *, const u8 *);
int crypto_core_salsa20(u8 *, const u8 *, const u8 *, const u8 *);
int crypto_core_hsalsa20(u8 *, const u8 *, const u8 *, const u8 *);
int crypto_stream_salsa20_xor(u8 *, const u8 *, u64, const u8 *, const u8 *);
int crypto_stream_salsa20(u8 *, u64, const u8 *, const u8 *);
int crypto_stream(u8 *, u64, const u8 *, const u8 *);
int crypto_stream_xor(u8 *, const u8 *, u64, const u8 *, const u8 *);
int crypto_onetimeauth(u8 *, const u8 *, u64, const u8 *);
int crypto_onetimeauth_verify(const u8 *, const u8 *, u64, const u8 *);
int crypto_secretbox(u8 *, const u8 *, u64, const u8 *, const u8 *);
int crypto_secretbox_open(u8 *, const u8 *, u64, const u8 *, const u8 *);
int crypto_scalarmult(u8 *, const u8 *, const u8 *);
int crypto_scalarmult_base(u8 *, const u8 *);
int crypto_box_beforenm(u8 *, const u8 *, const u8 *);
int crypto_box_afternm(u8 *, const u8 *, u64, const u8 *, const u8 *);
int crypto_box_open_afternm(u8 *, const u8 *, u64, const u8 *, const u8 *);
int crypto_box(u8 *, const u8 *, u64, const u8 *, const u8 *, const u8 *);
int crypto_box_open(u8 *, const u8 *, u64, const u8 *, const u8 *, const u8 *);
int crypto_hashblocks(u8 *, const u8 *, u64);
int crypto_hash(u8 *, const u8 *, u64);
int crypto_sign_seed_keypair(u8 *, u8 *, const u8 *);
int crypto_sign(u8 *, u64 *, const u8 *, u64, const u8 *);
int crypto_sign_open(u8 *, u64 *, const u8 *, u64, const u8 *);
#endif
