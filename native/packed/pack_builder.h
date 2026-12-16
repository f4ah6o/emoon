#ifndef EMOON_PACKED_PACK_BUILDER_H
#define EMOON_PACKED_PACK_BUILDER_H

#include <cstdint>
#include <string>

namespace emoon::packed {

struct PackOptions {
  std::string runtime_path;
  std::string input_directory;
  std::string output_path;
  int compression_level = 19;
};

struct PackResult {
  std::uint64_t file_count = 0;
  std::uint64_t uncompressed_bytes = 0;
  std::uint64_t payload_bytes = 0;
  std::uint64_t output_bytes = 0;
};

bool pack_distribution(const PackOptions& options, PackResult* result, std::string* error);

}  // namespace emoon::packed

#endif  // EMOON_PACKED_PACK_BUILDER_H
