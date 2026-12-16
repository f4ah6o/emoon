#ifndef EMOON_PACKED_PACK_FORMAT_H
#define EMOON_PACKED_PACK_FORMAT_H

#include <array>
#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace emoon::packed {

using Sha256Digest = std::array<std::uint8_t, 32>;

inline constexpr std::array<std::uint8_t, 8> kFooterMagic{'E', 'M', 'O', 'O', 'N', 'P', 'C', 'K'};
inline constexpr std::array<std::uint8_t, 8> kManifestMagic{'E', 'M', 'O', 'O', 'N', 'M', 'F', '1'};
inline constexpr std::uint32_t kFormatVersion = 1;
inline constexpr std::uint64_t kFooterLength = 160;
inline constexpr std::uint64_t kManifestHeaderLength = 24;
inline constexpr std::uint64_t kManifestEntryFixedLength = 64;
inline constexpr std::uint64_t kMaxManifestLength = 128ULL * 1024ULL * 1024ULL;
inline constexpr std::uint64_t kMaxEntryCount = 1000000;
inline constexpr std::uint64_t kMaxPathLength = 4096;
inline constexpr std::uint64_t kMaxPathDepth = 128;

struct ManifestEntry {
  std::string path;
  std::uint64_t size = 0;
  bool executable = false;
  Sha256Digest sha256{};
  std::uint64_t compressed_offset = 0;
  std::uint64_t compressed_length = 0;
};

struct Footer {
  std::uint64_t payload_offset = 0;
  std::uint64_t payload_length = 0;
  std::uint64_t manifest_offset = 0;
  std::uint64_t manifest_length = 0;
  Sha256Digest payload_sha256{};
  Sha256Digest manifest_sha256{};
  std::uint64_t entry_count = 0;
};

bool valid_relative_path(const std::string& path, std::string* error);
bool path_less_bytewise(const std::string& a, const std::string& b);

bool validate_manifest_entries(const std::vector<ManifestEntry>& entries,
                               std::uint64_t payload_length,
                               std::string* error);

std::vector<std::uint8_t> encode_manifest(const std::vector<ManifestEntry>& entries);
bool decode_manifest(const std::vector<std::uint8_t>& bytes,
                     std::uint64_t payload_length,
                     std::uint64_t expected_entry_count,
                     std::vector<ManifestEntry>* entries,
                     std::string* error);

std::array<std::uint8_t, kFooterLength> encode_footer(const Footer& footer);
bool decode_footer(const std::array<std::uint8_t, kFooterLength>& bytes,
                   Footer* footer,
                   std::string* error);
bool validate_footer_geometry(const Footer& footer,
                              std::uint64_t file_size,
                              std::string* error);

std::string hex_digest(const Sha256Digest& digest);
bool digest_equal(const Sha256Digest& a, const Sha256Digest& b);

}  // namespace emoon::packed

#endif  // EMOON_PACKED_PACK_FORMAT_H
