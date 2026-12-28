#pragma once

// File documents only. Network/custom protocols keep their explicit edge
// allowlist. Never delegate a renderer module request to Node's require().
#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>
#if defined(__linux__) || defined(__APPLE__)
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

namespace emoon_local {

constexpr size_t kMaxModule = 8 * 1024 * 1024;
constexpr size_t kMaxSources = 64 * 1024 * 1024;

inline std::optional<std::string> resolve(std::string_view parent, std::string_view spec) {
  if (parent.empty() || parent.size() > 4096 || spec.size() > 4096 ||
      (spec.substr(0, 2) != "./" && spec.substr(0, 3) != "../")) return {};
  parent = parent.substr(0, parent.find_first_of("?#"));
  const auto slash = parent.rfind('/');
  const std::string path = std::string(parent.substr(0, slash == std::string_view::npos ? 0 : slash + 1)) +
                           std::string(spec);
  // Fail closed on unsupported encodings, URLs, query identities and
  // separators. Only literal, relative, local JS imports are accepted.
  if (path.empty() || path.size() > 4096 || path.front() == '/' || path.back() == '/') return {};
  std::vector<std::string_view> parts;
  for (size_t begin = 0; begin < path.size();) {
    size_t end = path.find('/', begin);
    if (end == std::string::npos) end = path.size();
    const auto part = std::string_view(path).substr(begin, end - begin);
    begin = end + 1;
    if (part.empty() || part == ".") continue;
    if (part == "..") {
      if (parts.empty()) return {};
      parts.pop_back();
      continue;
    }
    if (part.find_first_not_of("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-@+.~") !=
        std::string_view::npos) return {};
    parts.push_back(part);
  }
  if (parts.empty()) return {};
  std::string key;
  for (const auto part : parts) {
    if (!key.empty()) key += '/';
    key += part;
  }
  const auto ext = key.rfind('.');
  if (ext == std::string::npos || (key.substr(ext) != ".js" && key.substr(ext) != ".mjs")) return {};
  return key;
}

inline std::optional<std::string> read_source(const std::string& root, const std::string& key,
                                              size_t budget) {
#if defined(__linux__) || defined(__APPLE__)
  struct Fd {
    int fd;
    ~Fd() { if (fd >= 0) close(fd); }
  } dir{open(root.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_DIRECTORY)};
  if (dir.fd < 0) return {};
  size_t begin = 0;
  for (;;) {
    const size_t end = key.find('/', begin);
    const auto part = key.substr(begin, end - begin);
    if (part.empty() || part == "." || part == ".." || part.find('\0') != std::string::npos) return {};
    const int flags = O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK |
                      (end == std::string::npos ? 0 : O_DIRECTORY);
    const int next = openat(dir.fd, part.c_str(), flags);
    if (next < 0) return {};
    close(dir.fd);
    dir.fd = next;
    if (end == std::string::npos) break;
    begin = end + 1;
  }
  struct stat info {};
  if (fstat(dir.fd, &info) || !S_ISREG(info.st_mode) || info.st_size < 0 ||
      static_cast<uint64_t>(info.st_size) > kMaxModule ||
      static_cast<uint64_t>(info.st_size) > budget) return {};
  std::string source(static_cast<size_t>(info.st_size), '\0');
  for (size_t offset = 0; offset < source.size();) {
    const auto count = read(dir.fd, source.data() + offset, source.size() - offset);
    if (count <= 0) return {};
    offset += static_cast<size_t>(count);
  }
  return source;
#else
  (void)root; (void)key; (void)budget;
  return {};
#endif
}

inline std::string file_url(const std::string& path) {
  std::string url("file://");
  constexpr char hex[] = "0123456789ABCDEF";
  for (unsigned char c : path) {
    if (c <= 0x20 || c >= 0x7f || c == '?' || c == '#' || c == '%') {
      url += '%';
      url += hex[c >> 4];
      url += hex[c & 15];
    } else url += c;
  }
  return url;
}

}  // namespace emoon_local
