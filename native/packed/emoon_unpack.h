#ifndef EMOON_PACKED_EMOON_UNPACK_H
#define EMOON_PACKED_EMOON_UNPACK_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define EMOON_UNPACK_ROOT_CAPACITY 4096

int emoon_unpack_self(char* root, size_t capacity);
int emoon_packed_read_entry(const char* rel_path,
                            unsigned char* out,
                            size_t capacity,
                            size_t* out_len);

#ifdef __cplusplus
}
#endif

#endif  // EMOON_PACKED_EMOON_UNPACK_H
