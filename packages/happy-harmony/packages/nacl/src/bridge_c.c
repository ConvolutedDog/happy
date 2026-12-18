/* Host C11 adapter and native tests exposed only through test builds, never the API. */
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include "../vendor/tweetnacl/tweetnacl.c"
#include "portable.h"
int happy_nacl_c14n(const uint8_t *m, size_t n, uint8_t *out) {
  if (n < 16) return -1;
  memcpy(out, m, n);
  return crypto_secretbox_open(out + 16, m, n, out + 32, out);
}
