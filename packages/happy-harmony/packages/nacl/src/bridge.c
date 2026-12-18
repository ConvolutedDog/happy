/* Node-API bridge for the Happy NaCl primitives. */
#include <errno.h>
#include <stdint.h>
#include <string.h>
#include <stdlib.h>
#ifndef __APPLE__
#include <sys/random.h>
#endif

#ifdef HAPPY_NAPI_HOST
#include <node_api.h>
#else
#include <napi/native_api.h>
#endif
#include "../vendor/tweetnacl/tweetnacl.h"

enum {
    KEY_BYTES = 32, NONCE_BYTES = 24, MAC_BYTES = 16,
    HASH_BYTES = 64, SIGN_BYTES = 64, SIGN_SK_BYTES = 64, SHA512_BLOCK_BYTES = 128
};

typedef struct { const u8 *data; size_t len; } bytes;

static napi_value error(napi_env env, const char *code, const char *message) {
    napi_throw_error(env, code, message);
    return NULL;
}

static napi_value invalid(napi_env env, const char *message) {
    return error(env, "ERR_CRYPTO_INVALID", message);
}

static void wipe(void *ptr, size_t len) {
    volatile u8 *p = ptr;
    while (len--) *p++ = 0;
}

static void wipe_free(void *ptr, size_t len) {
    wipe(ptr, len);
    free(ptr);
}

static bool read_bytes(napi_env env, napi_value value, bytes *out) {
    static const u8 empty = 0;
    bool typed, array, detached;
    napi_typedarray_type type;
    napi_value buffer;
    void *base;
    size_t len, offset, capacity;
    /* Compute the view address from the backing buffer. The data returned by
     * get_typedarray_info already includes byteOffset on Node. */
    if (napi_is_typedarray(env, value, &typed) != napi_ok || !typed ||
        napi_get_typedarray_info(env, value, &type, &len, NULL, &buffer, &offset) != napi_ok ||
        type != napi_uint8_array ||
        napi_is_arraybuffer(env, buffer, &array) != napi_ok || !array ||
        napi_is_detached_arraybuffer(env, buffer, &detached) != napi_ok || detached ||
        napi_get_arraybuffer_info(env, buffer, &base, &capacity) != napi_ok ||
        offset > capacity || len > capacity - offset || (len && !base)) {
        napi_throw_type_error(env, "ERR_INVALID_ARG_TYPE", "expected a Uint8Array with a live ArrayBuffer");
        return false;
    }
    out->data = len ? (const u8 *)base + offset : &empty;
    out->len = len;
    return true;
}

static bool args(napi_env env, napi_callback_info info, size_t expected, napi_value values[5]) {
    size_t argc = expected + 1;
    if (napi_get_cb_info(env, info, &argc, values, NULL, NULL) != napi_ok || argc != expected) {
        napi_throw_type_error(env, "ERR_INVALID_ARG_COUNT", "unexpected argument count");
        return false;
    }
    return true;
}

static bool byte_args(napi_env env, napi_callback_info info, size_t count, bytes *out) {
    napi_value values[5];
    if (!args(env, info, count, values)) return false;
    for (size_t i = 0; i < count; ++i) {
        if (!read_bytes(env, values[i], out + i)) return false;
    }
    return true;
}

static napi_value new_bytes(napi_env env, size_t len, void **data) {
    napi_value buffer, typed;
    if (napi_create_arraybuffer(env, len, data, &buffer) != napi_ok ||
        napi_create_typedarray(env, napi_uint8_array, len, buffer, 0, &typed) != napi_ok)
        return error(env, "ERR_CRYPTO_ALLOC", "could not allocate output");
    return typed;
}

static napi_value bytes_out(napi_env env, const u8 *p, size_t len) {
    void *data;
    napi_value typed = new_bytes(env, len, &data);
    if (typed && len) memcpy(data, p, len);
    return typed;
}

static bool random_bytes(void *out, size_t len) {
#ifdef __APPLE__
    if (len) arc4random_buf(out, len);
#else
    u8 *p = out;
    while (len) {
        /* Bound each OS call and handle interruption or a short read. */
        ssize_t got = getrandom(p, len < 256 ? len : 256, 0);
        if (got < 0 && errno == EINTR) continue;
        if (got <= 0) return false;
        p += got;
        len -= (size_t)got;
    }
#endif
    return true;
}

static napi_value random_out(napi_env env, napi_callback_info info) {
    napi_value values[5];
    double length;
    if (!args(env, info, 1, values)) return NULL;
    if (napi_get_value_double(env, values[0], &length) != napi_ok ||
        !(length >= 0 && length <= UINT32_MAX) || length != (uint32_t)length)
        return invalid(env, "expected a nonnegative integer byte count");
    void *data;
    size_t len = (size_t)length;
    napi_value out = new_bytes(env, len, &data);
    if (!out) return NULL;
    if (!random_bytes(data, len)) {
        wipe(data, len);
        return error(env, "ERR_CRYPTO_RANDOM", "system random unavailable");
    }
    return out;
}

static napi_value keypair(napi_env env, const u8 *pk, const u8 *sk, size_t sk_len) {
    napi_value object;
    if (napi_create_object(env, &object) != napi_ok) return NULL;
    napi_value public_key = bytes_out(env, pk, KEY_BYTES);
    if (!public_key || napi_set_named_property(env, object, "publicKey", public_key) != napi_ok)
        return NULL;
    napi_value secret_key = bytes_out(env, sk, sk_len);
    if (!secret_key || napi_set_named_property(env, object, "secretKey", secret_key) != napi_ok)
        return NULL;
    return object;
}

static napi_value box_seed(napi_env env, napi_callback_info info) {
    bytes a[1];
    if (!byte_args(env, info, 1, a)) return NULL;
    if (a[0].len != KEY_BYTES) return invalid(env, "box seed must be 32 bytes");
    u8 hash[HASH_BYTES], pk[KEY_BYTES];
    crypto_hash(hash, a[0].data, KEY_BYTES);
    crypto_scalarmult_base(pk, hash);
    napi_value result = keypair(env, pk, hash, KEY_BYTES);
    wipe(hash, sizeof hash);
    return result;
}

static napi_value box_keypair(napi_env env, napi_callback_info info) {
    napi_value a[5];
    if (!args(env, info, 0, a)) return NULL;
    u8 sk[KEY_BYTES], pk[KEY_BYTES];
    if (!random_bytes(sk, sizeof sk)) {
        wipe(sk, sizeof sk);
        return error(env, "ERR_CRYPTO_RANDOM", "system random unavailable");
    }
    crypto_scalarmult_base(pk, sk);
    napi_value result = keypair(env, pk, sk, sizeof sk);
    wipe(sk, sizeof sk);
    return result;
}

static bool shared_secret(u8 out[KEY_BYTES], const u8 *sk, const u8 *pk) {
    static const u8 zero[KEY_BYTES] = {0};
    crypto_scalarmult(out, sk, pk);
    return crypto_verify_32(out, zero) != 0;
}

static napi_value scalar_mult(napi_env env, napi_callback_info info) {
    bytes a[2];
    if (!byte_args(env, info, 2, a)) return NULL;
    if (a[0].len != KEY_BYTES || a[1].len != KEY_BYTES)
        return invalid(env, "X25519 keys must be 32 bytes");
    u8 shared[KEY_BYTES];
    napi_value result = shared_secret(shared, a[0].data, a[1].data) ?
        bytes_out(env, shared, sizeof shared) : invalid(env, "key agreement failed");
    wipe(shared, sizeof shared);
    return result;
}

static napi_value scalar_mult_base(napi_env env, napi_callback_info info) {
    bytes a[1];
    if (!byte_args(env, info, 1, a)) return NULL;
    if (a[0].len != KEY_BYTES) return invalid(env, "X25519 secret key must be 32 bytes");
    u8 pk[KEY_BYTES];
    crypto_scalarmult_base(pk, a[0].data);
    return bytes_out(env, pk, sizeof pk);
}

static bool box_key(u8 key[KEY_BYTES], const u8 *pk, const u8 *sk) {
    static const u8 zero[16] = {0}, sigma[] = "expand 32-byte k";
    u8 shared[KEY_BYTES];
    bool ok = shared_secret(shared, sk, pk);
    if (ok) crypto_core_hsalsa20(key, zero, shared, sigma);
    wipe(shared, sizeof shared);
    return ok;
}

static napi_value crypt_box(napi_env env, napi_callback_info info, bool opening, bool public_key) {
    bytes a[4];
    if (!byte_args(env, info, public_key ? 4 : 3, a)) return NULL;
    if (a[1].len != NONCE_BYTES || a[2].len != KEY_BYTES || (public_key && a[3].len != KEY_BYTES))
        return invalid(env, "invalid nonce or key length");
    if (opening && a[0].len < MAC_BYTES) return invalid(env, "authentication failed");

    /* The NaCl padded API operates over 32 zero bytes || message, or 16
     * zero bytes || MAC || ciphertext. It supports the same input/output
     * buffer; expose only MAC || ciphertext or the authenticated plaintext. */
    size_t pad = opening ? 16 : 32;
    if (a[0].len > SIZE_MAX - pad) return invalid(env, "input too large");
    u8 derived[KEY_BYTES];
    const u8 *key = a[2].data;
    if (public_key) {
        if (!box_key(derived, a[2].data, a[3].data))
            return invalid(env, opening ? "authentication failed" : "key agreement failed");
        key = derived;
    }
    size_t len = a[0].len + pad;
    u8 *buffer = malloc(len);
    if (!buffer) {
        wipe(derived, sizeof derived);
        return error(env, "ERR_CRYPTO_ALLOC", "could not allocate box buffer");
    }
    memset(buffer, 0, pad);
    memcpy(buffer + pad, a[0].data, a[0].len);
    int status = opening ?
        crypto_secretbox_open(buffer, buffer, len, a[1].data, key) :
        crypto_secretbox(buffer, buffer, len, a[1].data, key);
    size_t skip = opening ? 32 : 16;
    napi_value out = status == 0 ?
        bytes_out(env, buffer + skip, len - skip) : invalid(env, "authentication failed");
    wipe_free(buffer, len);
    wipe(derived, sizeof derived);
    return out;
}

static napi_value box_easy(napi_env env, napi_callback_info info) { return crypt_box(env, info, false, true); }
static napi_value box_open(napi_env env, napi_callback_info info) { return crypt_box(env, info, true, true); }
static napi_value secretbox_easy(napi_env env, napi_callback_info info) { return crypt_box(env, info, false, false); }
static napi_value secretbox_open(napi_env env, napi_callback_info info) { return crypt_box(env, info, true, false); }

static napi_value sign_seed(napi_env env, napi_callback_info info) {
    bytes a[1];
    if (!byte_args(env, info, 1, a)) return NULL;
    if (a[0].len != KEY_BYTES) return invalid(env, "sign seed must be 32 bytes");
    u8 sk[SIGN_SK_BYTES], pk[KEY_BYTES];
    crypto_sign_seed_keypair(pk, sk, a[0].data);
    napi_value result = keypair(env, pk, sk, sizeof sk);
    wipe(sk, sizeof sk);
    return result;
}

static napi_value sign_detached(napi_env env, napi_callback_info info) {
    bytes a[2];
    if (!byte_args(env, info, 2, a)) return NULL;
    if (a[1].len != SIGN_SK_BYTES) return invalid(env, "sign secret key must be 64 bytes");
    if (a[0].len > SIZE_MAX - SIGN_BYTES) return invalid(env, "message too large");
    size_t size = a[0].len + SIGN_BYTES;
    u8 *signed_message = malloc(size);
    if (!signed_message) return error(env, "ERR_CRYPTO_ALLOC", "could not allocate sign buffer");
    u64 length;
    int status = crypto_sign(signed_message, &length, a[0].data, a[0].len, a[1].data);
    napi_value result = status == 0 && length == size ?
        bytes_out(env, signed_message, SIGN_BYTES) : invalid(env, "signing failed");
    wipe_free(signed_message, size);
    return result;
}

static napi_value sign_verify(napi_env env, napi_callback_info info) {
    bytes a[3];
    if (!byte_args(env, info, 3, a)) return NULL;
    if (a[1].len != SIGN_BYTES || a[2].len != KEY_BYTES)
        return invalid(env, "signature and public key must be 64 and 32 bytes");
    if (a[0].len > SIZE_MAX - SIGN_BYTES) return invalid(env, "message too large");
    size_t size = a[0].len + SIGN_BYTES;
    u8 *signed_message = malloc(size), *opened = malloc(size);
    if (!signed_message || !opened) {
        free(signed_message);
        free(opened);
        return error(env, "ERR_CRYPTO_ALLOC", "could not allocate verify buffer");
    }
    memcpy(signed_message, a[1].data, SIGN_BYTES);
    memcpy(signed_message + SIGN_BYTES, a[0].data, a[0].len);
    u64 length;
    bool verified = crypto_sign_open(opened, &length, signed_message, size, a[2].data) == 0 &&
        length == a[0].len;
    wipe_free(signed_message, size);
    wipe_free(opened, size);
    napi_value result;
    return napi_get_boolean(env, verified, &result) == napi_ok ? result : NULL;
}

static napi_value sha512(napi_env env, napi_callback_info info) {
    bytes a[1];
    if (!byte_args(env, info, 1, a)) return NULL;
    u8 hash[HASH_BYTES];
    crypto_hash(hash, a[0].data, a[0].len);
    napi_value result = bytes_out(env, hash, sizeof hash);
    wipe(hash, sizeof hash);
    return result;
}

static napi_value hmac_sha512(napi_env env, napi_callback_info info) {
    bytes a[2];
    if (!byte_args(env, info, 2, a)) return NULL;
    if (a[1].len > SIZE_MAX - SHA512_BLOCK_BYTES) return invalid(env, "message too large");
    size_t size = SHA512_BLOCK_BYTES + a[1].len;
    u8 *inner = malloc(size);
    if (!inner) return error(env, "ERR_CRYPTO_ALLOC", "could not allocate HMAC buffer");
    u8 key[SHA512_BLOCK_BYTES] = {0}, outer[SHA512_BLOCK_BYTES + HASH_BYTES], hash[HASH_BYTES];
    if (a[0].len > SHA512_BLOCK_BYTES) crypto_hash(key, a[0].data, a[0].len);
    else memcpy(key, a[0].data, a[0].len);
    for (size_t i = 0; i < SHA512_BLOCK_BYTES; ++i) {
        inner[i] = key[i] ^ 0x36;
        outer[i] = key[i] ^ 0x5c;
    }
    memcpy(inner + SHA512_BLOCK_BYTES, a[1].data, a[1].len);
    crypto_hash(outer + SHA512_BLOCK_BYTES, inner, size);
    crypto_hash(hash, outer, sizeof outer);
    napi_value result = bytes_out(env, hash, sizeof hash);
    wipe_free(inner, size);
    wipe(key, sizeof key);
    wipe(outer, sizeof outer);
    wipe(hash, sizeof hash);
    return result;
}

static napi_value init(napi_env env, napi_value exports) {
    static const struct { const char *name; napi_callback call; } methods[] = {
        {"random", random_out}, {"sha512", sha512}, {"hmacSha512", hmac_sha512},
        {"boxSeedKeypair", box_seed}, {"boxKeypair", box_keypair},
        {"scalarMult", scalar_mult}, {"scalarMultBase", scalar_mult_base},
        {"boxEasy", box_easy}, {"boxOpen", box_open},
        {"secretboxEasy", secretbox_easy}, {"secretboxOpen", secretbox_open},
        {"signSeedKeypair", sign_seed}, {"signDetached", sign_detached}, {"signVerify", sign_verify}
    };
    for (size_t i = 0; i < sizeof methods / sizeof methods[0]; ++i) {
        napi_value fn;
        if (napi_create_function(env, methods[i].name, NAPI_AUTO_LENGTH, methods[i].call, NULL, &fn) != napi_ok ||
            napi_set_named_property(env, exports, methods[i].name, fn) != napi_ok) return NULL;
    }
    return exports;
}

NAPI_MODULE(happy_nacl, init)
