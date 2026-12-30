// Operations not yet exposed by Blood's crypto.Crypto service.
// Link to the same pinned, symbol-prefixed AWS-LC archive as crypto.awslc.
#include <openssl/curve25519.h>
#include <openssl/digest.h>
#include <openssl/hkdf.h>
#include <openssl/mem.h>
#include <openssl/sha.h>
#include <string.h>
#ifndef OPENSSL_IS_AWSLC
#error AWS-LC is required
#endif

void ka_public(const uint8_t *secret, uint8_t *out) {
    X25519_public_from_private(out, secret);
}

int32_t ka_shared(const uint8_t *secret, const uint8_t *peer, uint8_t *out) {
    return X25519(out, secret, peer);
}

int32_t ka_derive(const uint8_t *secret, const uint8_t *salt, size_t salt_len,
                  const uint8_t *info, size_t info_len, uint8_t *out, size_t out_len) {
    return HKDF(out, out_len, EVP_sha256(), secret, 32, salt, salt_len, info, info_len);
}

// Keep the pointer-free streaming context inline, including for interrupted
// uploads. Copy into an aligned local before handing it to AWS-LC.
_Static_assert(sizeof(SHA256_CTX) <= 128, "SHA-256 state size");
void ka_sha_init(uint8_t *state) {
    SHA256_CTX ctx = {0};
    SHA256_Init(&ctx);
    memcpy(state, &ctx, sizeof(ctx));
}

void ka_sha_update(uint8_t *state, const uint8_t *data, size_t len) {
    SHA256_CTX ctx;
    memcpy(&ctx, state, sizeof(ctx));
    if (len) SHA256_Update(&ctx, data, len);
    memcpy(state, &ctx, sizeof(ctx));
    OPENSSL_cleanse(&ctx, sizeof(ctx));
}

void ka_sha_finish(uint8_t *state, uint8_t *out) {
    SHA256_CTX ctx;
    memcpy(&ctx, state, sizeof(ctx));
    SHA256_Final(out, &ctx);
    OPENSSL_cleanse(state, sizeof(ctx));
    OPENSSL_cleanse(&ctx, sizeof(ctx));
}
