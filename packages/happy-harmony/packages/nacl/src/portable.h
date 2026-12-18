/* N-API view and output helpers; private to the native bridge, no JS implementation fallback. */
#ifndef HAPPY_NACL_PORTABLE_H
#define HAPPY_NACL_PORTABLE_H

#include <stddef.h>
#include <stdint.h>

int happy_nacl_c14n(const uint8_t *m, size_t n, uint8_t *out);
#endif
