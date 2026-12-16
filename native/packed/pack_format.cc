#include "pack_format.h"

#include "hash_util.h"

#include <algorithm>
#include <cstring>
#include <limits>
#include <string_view>
#include <utility>

namespace emoon::packed {
namespace {

void set_error(std::string* error, const std::string& message) {
  if (error != nullptr) {
    *error = message;
  }
}

void append_u32le(std::vector<std::uint8_t>& out, std::uint32_t value) {
  out.push_back(static_cast<std::uint8_t>(value));
  out.push_back(static_cast<std::uint8_t>(value >> 8U));
  out.push_back(static_cast<std::uint8_t>(value >> 16U));
  out.push_back(static_cast<std::uint8_t>(value >> 24U));
}

void append_u64le(std::vector<std::uint8_t>& out, std::uint64_t value) {
  for (unsigned int shift = 0; shift < 64; shift += 8) {
    out.push_back(static_cast<std::uint8_t>(value >> shift));
  }
}

void put_u32le(std::uint8_t* out, std::uint32_t value) {
  out[0] = static_cast<std::uint8_t>(value);
  out[1] = static_cast<std::uint8_t>(value >> 8U);
  out[2] = static_cast<std::uint8_t>(value >> 16U);
  out[3] = static_cast<std::uint8_t>(value >> 24U);
}

void put_u64le(std::uint8_t* out, std::uint64_t value) {
  for (unsigned int shift = 0; shift < 64; shift += 8) {
    out[shift / 8] = static_cast<std::uint8_t>(value >> shift);
  }
}

std::uint32_t read_u32le(const std::uint8_t* in) {
  return static_cast<std::uint32_t>(in[0]) |
         (static_cast<std::uint32_t>(in[1]) << 8U) |
         (static_cast<std::uint32_t>(in[2]) << 16U) |
         (static_cast<std::uint32_t>(in[3]) << 24U);
}

std::uint64_t read_u64le(const std::uint8_t* in) {
  std::uint64_t value = 0;
  for (unsigned int index = 0; index < 8; ++index) {
    value |= static_cast<std::uint64_t>(in[index]) << (index * 8U);
  }
  return value;
}

bool checked_add(std::uint64_t a, std::uint64_t b, std::uint64_t* result) {
  if (a > std::numeric_limits<std::uint64_t>::max() - b) {
    return false;
  }
  *result = a + b;
  return true;
}

}  // namespace

bool valid_relative_path(const std::string& path, std::string* error) {
  if (path.empty()) {
    set_error(error, "empty relative path");
    return false;
  }
  if (path.size() > kMaxPathLength) {
    set_error(error, "relative path exceeds 4096 bytes");
    return false;
  }
  if (path.front() == '/') {
    set_error(error, "relative path begins with '/'");
    return false;
  }
  if (path.back() == '/') {
    set_error(error, "relative path ends with '/'");
    return false;
  }

  std::uint64_t depth = 0;
  std::size_t component_start = 0;
  for (std::size_t index = 0; index <= path.size(); ++index) {
    const bool at_end = index == path.size();
    const char ch = at_end ? '/' : path[index];
    if (!at_end && ch == '\0') {
      set_error(error, "relative path contains NUL");
      return false;
    }
    if (ch != '/') {
      continue;
    }

    const std::size_t component_length = index - component_start;
    ++depth;
    if (component_length == 0) {
      set_error(error, "relative path contains an empty component");
      return false;
    }
    if (component_length > 255) {
      set_error(error, "relative path component exceeds 255 bytes");
      return false;
    }
    const std::string_view component(path.data() + component_start, component_length);
    if (component == "." || component == "..") {
      set_error(error, "relative path contains a traversal component");
      return false;
    }
    component_start = index + 1;
  }

  if (depth > kMaxPathDepth) {
    set_error(error, "relative path exceeds maximum depth");
    return false;
  }
  return true;
}

bool path_less_bytewise(const std::string& a, const std::string& b) {
  const std::size_t common = std::min(a.size(), b.size());
  for (std::size_t index = 0; index < common; ++index) {
    const auto left = static_cast<std::uint8_t>(a[index]);
    const auto right = static_cast<std::uint8_t>(b[index]);
    if (left != right) {
      return left < right;
    }
  }
  return a.size() < b.size();
}

bool validate_manifest_entries(const std::vector<ManifestEntry>& entries,
                               std::uint64_t payload_length,
                               std::string* error) {
  if (entries.size() > kMaxEntryCount) {
    set_error(error, "manifest contains too many entries");
    return false;
  }

  std::uint64_t expected_offset = 0;
  for (std::size_t index = 0; index < entries.size(); ++index) {
    const ManifestEntry& entry = entries[index];
    std::string path_error;
    if (!valid_relative_path(entry.path, &path_error)) {
      set_error(error, "invalid manifest path for entry " + std::to_string(index) + ": " + path_error);
      return false;
    }
    if (index > 0) {
      const std::string& previous = entries[index - 1].path;
      if (previous == entry.path) {
        set_error(error, "manifest contains duplicate path: " + entry.path);
        return false;
      }
      if (!path_less_bytewise(previous, entry.path)) {
        set_error(error, "manifest entries are not sorted bytewise");
        return false;
      }
    }
    if (entry.compressed_length < 4) {
      set_error(error, "manifest entry compressed length is shorter than zstd frame magic: " + entry.path);
      return false;
    }
    if (entry.compressed_offset != expected_offset) {
      set_error(error, "manifest compressed extents are not contiguous and ordered");
      return false;
    }
    if (!checked_add(expected_offset, entry.compressed_length, &expected_offset)) {
      set_error(error, "manifest compressed extent overflows 64 bits");
      return false;
    }
  }

  if (expected_offset != payload_length) {
    set_error(error, "manifest compressed extents do not cover the payload exactly");
    return false;
  }
  return true;
}

std::vector<std::uint8_t> encode_manifest(const std::vector<ManifestEntry>& entries) {
  std::vector<std::uint8_t> out;
  out.reserve(kManifestHeaderLength +
              entries.size() * (kManifestEntryFixedLength + 32));
  out.insert(out.end(), kManifestMagic.begin(), kManifestMagic.end());
  append_u32le(out, kFormatVersion);
  append_u32le(out, 0);
  append_u64le(out, entries.size());

  for (const ManifestEntry& entry : entries) {
    append_u32le(out, static_cast<std::uint32_t>(entry.path.size()));
    append_u32le(out, entry.executable ? 1U : 0U);
    append_u64le(out, entry.size);
    append_u64le(out, entry.compressed_offset);
    append_u64le(out, entry.compressed_length);
    out.insert(out.end(), entry.sha256.begin(), entry.sha256.end());
    out.insert(out.end(), entry.path.begin(), entry.path.end());
  }
  return out;
}

bool decode_manifest(const std::vector<std::uint8_t>& bytes,
                     std::uint64_t payload_length,
                     std::uint64_t expected_entry_count,
                     std::vector<ManifestEntry>* entries,
                     std::string* error) {
  if (entries == nullptr) {
    set_error(error, "manifest decode output pointer is null");
    return false;
  }
  entries->clear();

  if (bytes.size() < kManifestHeaderLength) {
    set_error(error, "manifest is shorter than its header");
    return false;
  }
  if (bytes.size() > kMaxManifestLength) {
    set_error(error, "manifest exceeds maximum supported length");
    return false;
  }
  if (!std::equal(kManifestMagic.begin(), kManifestMagic.end(), bytes.data())) {
    set_error(error, "manifest magic mismatch");
    return false;
  }
  if (read_u32le(bytes.data() + 8) != kFormatVersion) {
    set_error(error, "manifest version mismatch");
    return false;
  }
  if (read_u32le(bytes.data() + 12) != 0) {
    set_error(error, "manifest flags must be zero");
    return false;
  }
  const std::uint64_t count = read_u64le(bytes.data() + 16);
  if (count != expected_entry_count) {
    set_error(error, "manifest entry count does not match footer");
    return false;
  }
  if (count > kMaxEntryCount) {
    set_error(error, "manifest entry count exceeds maximum");
    return false;
  }

  std::size_t position = static_cast<std::size_t>(kManifestHeaderLength);
  entries->reserve(static_cast<std::size_t>(count));
  for (std::uint64_t index = 0; index < count; ++index) {
    if (bytes.size() - position < kManifestEntryFixedLength) {
      set_error(error, "manifest entry fixed portion is truncated");
      return false;
    }
    const std::uint8_t* fixed = bytes.data() + position;
    const std::uint32_t path_length = read_u32le(fixed);
    const std::uint32_t executable = read_u32le(fixed + 4);
    if (executable > 1) {
      set_error(error, "manifest executable field is not boolean");
      return false;
    }

    ManifestEntry entry;
    entry.executable = executable != 0;
    entry.size = read_u64le(fixed + 8);
    entry.compressed_offset = read_u64le(fixed + 16);
    entry.compressed_length = read_u64le(fixed + 24);
    std::copy_n(fixed + 32, entry.sha256.size(), entry.sha256.begin());
    position += static_cast<std::size_t>(kManifestEntryFixedLength);

    if (path_length == 0 || path_length > kMaxPathLength) {
      set_error(error, "manifest path length is outside supported bounds");
      return false;
    }
    if (static_cast<std::uint64_t>(bytes.size() - position) < path_length) {
      set_error(error, "manifest path is truncated");
      return false;
    }
    entry.path.assign(reinterpret_cast<const char*>(bytes.data() + position), path_length);
    position += path_length;
    entries->push_back(std::move(entry));
  }

  if (position != bytes.size()) {
    set_error(error, "manifest contains trailing bytes");
    return false;
  }
  return validate_manifest_entries(*entries, payload_length, error);
}

std::array<std::uint8_t, kFooterLength> encode_footer(const Footer& footer) {
  std::array<std::uint8_t, kFooterLength> out{};
  std::copy(kFooterMagic.begin(), kFooterMagic.end(), out.data());
  put_u32le(out.data() + 8, kFormatVersion);
  put_u32le(out.data() + 12, static_cast<std::uint32_t>(kFooterLength));
  put_u64le(out.data() + 16, footer.payload_offset);
  put_u64le(out.data() + 24, footer.payload_length);
  put_u64le(out.data() + 32, footer.manifest_offset);
  put_u64le(out.data() + 40, footer.manifest_length);
  std::copy(footer.payload_sha256.begin(), footer.payload_sha256.end(), out.data() + 48);
  std::copy(footer.manifest_sha256.begin(), footer.manifest_sha256.end(), out.data() + 80);
  put_u64le(out.data() + 112, footer.entry_count);
  put_u64le(out.data() + 120, 0);

  const Sha256Digest checksum = sha256_bytes(out.data(), 128);
  std::copy(checksum.begin(), checksum.end(), out.data() + 128);
  return out;
}

bool decode_footer(const std::array<std::uint8_t, kFooterLength>& bytes,
                   Footer* footer,
                   std::string* error) {
  if (footer == nullptr) {
    set_error(error, "footer decode output pointer is null");
    return false;
  }
  if (!std::equal(kFooterMagic.begin(), kFooterMagic.end(), bytes.data())) {
    set_error(error, "footer magic mismatch");
    return false;
  }
  const Sha256Digest expected_checksum = sha256_bytes(bytes.data(), 128);
  Sha256Digest actual_checksum{};
  std::copy_n(bytes.data() + 128, actual_checksum.size(), actual_checksum.begin());
  if (!digest_equal(expected_checksum, actual_checksum)) {
    set_error(error, "footer checksum mismatch");
    return false;
  }
  if (read_u32le(bytes.data() + 8) != kFormatVersion) {
    set_error(error, "footer version mismatch");
    return false;
  }
  if (read_u32le(bytes.data() + 12) != kFooterLength) {
    set_error(error, "footer length mismatch");
    return false;
  }
  if (read_u64le(bytes.data() + 120) != 0) {
    set_error(error, "footer flags must be zero");
    return false;
  }

  footer->payload_offset = read_u64le(bytes.data() + 16);
  footer->payload_length = read_u64le(bytes.data() + 24);
  footer->manifest_offset = read_u64le(bytes.data() + 32);
  footer->manifest_length = read_u64le(bytes.data() + 40);
  std::copy_n(bytes.data() + 48, footer->payload_sha256.size(), footer->payload_sha256.begin());
  std::copy_n(bytes.data() + 80, footer->manifest_sha256.size(), footer->manifest_sha256.begin());
  footer->entry_count = read_u64le(bytes.data() + 112);
  if (footer->entry_count > kMaxEntryCount) {
    set_error(error, "footer entry count exceeds maximum");
    return false;
  }
  return true;
}

bool validate_footer_geometry(const Footer& footer,
                              std::uint64_t file_size,
                              std::string* error) {
  if (file_size < kFooterLength) {
    set_error(error, "file is shorter than the packed footer");
    return false;
  }
  if (footer.payload_offset == 0) {
    set_error(error, "payload offset must be nonzero");
    return false;
  }
  if (footer.manifest_length == 0 || footer.manifest_length > kMaxManifestLength) {
    set_error(error, "manifest length is outside supported bounds");
    return false;
  }

  std::uint64_t payload_end = 0;
  std::uint64_t manifest_end = 0;
  std::uint64_t footer_end = 0;
  if (!checked_add(footer.payload_offset, footer.payload_length, &payload_end) ||
      !checked_add(footer.manifest_offset, footer.manifest_length, &manifest_end) ||
      !checked_add(manifest_end, kFooterLength, &footer_end)) {
    set_error(error, "packed extents overflow 64 bits");
    return false;
  }
  if (footer.manifest_offset != payload_end) {
    set_error(error, "manifest does not immediately follow payload");
    return false;
  }
  if (footer_end != file_size) {
    set_error(error, "packed footer is not exactly at end of file");
    return false;
  }
  if (footer.payload_offset >= footer.manifest_offset && footer.payload_length != 0) {
    set_error(error, "payload bounds are invalid");
    return false;
  }
  return true;
}

std::string hex_digest(const Sha256Digest& digest) {
  static constexpr char digits[] = "0123456789abcdef";
  std::string out;
  out.resize(digest.size() * 2);
  for (std::size_t index = 0; index < digest.size(); ++index) {
    out[index * 2] = digits[digest[index] >> 4U];
    out[index * 2 + 1] = digits[digest[index] & 0x0fU];
  }
  return out;
}

bool digest_equal(const Sha256Digest& a, const Sha256Digest& b) {
  std::uint8_t difference = 0;
  for (std::size_t index = 0; index < a.size(); ++index) {
    difference |= static_cast<std::uint8_t>(a[index] ^ b[index]);
  }
  return difference == 0;
}

}  // namespace emoon::packed
