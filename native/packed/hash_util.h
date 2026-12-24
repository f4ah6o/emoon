#ifndef EMOON_PACKED_HASH_UTIL_H
#define EMOON_PACKED_HASH_UTIL_H

#include "pack_format.h"

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

struct evp_md_ctx_st;

namespace emoon::packed {

class Sha256Stream {
 public:
  Sha256Stream();
  ~Sha256Stream();

  Sha256Stream(const Sha256Stream&) = delete;
  Sha256Stream& operator=(const Sha256Stream&) = delete;

  bool valid() const;
  bool reset();
  bool update(const void* data, std::size_t size);
  bool finish(Sha256Digest* digest);

 private:
  struct evp_md_ctx_st* context_ = nullptr;
  bool finalized_ = false;
};

Sha256Digest sha256_bytes(const void* data, std::size_t size);
bool sha256_fd_range_with_scratch(int fd,
                                  std::uint64_t offset,
                                  std::uint64_t length,
                                  Sha256Stream* stream,
                                  std::vector<unsigned char>* buffer,
                                  Sha256Digest* digest,
                                  std::string* error);
bool sha256_fd_range(int fd,
                     std::uint64_t offset,
                     std::uint64_t length,
                     Sha256Digest* digest,
                     std::string* error);

std::string errno_message(const std::string& operation, int error_number);

}  // namespace emoon::packed

#endif  // EMOON_PACKED_HASH_UTIL_H
