#include "emoon_unpack.h"

#include "hash_util.h"
#include "pack_format.h"

#include <zstd.h>

#include <dirent.h>
#include <elf.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/file.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <mutex>
#include <random>
#include <string>
#include <thread>
#include <unordered_set>
#include <utility>
#include <vector>

namespace emoon::packed {
namespace {

bool fail(std::string* error, const std::string& message) {
  if (error != nullptr) {
    *error = message;
  }
  return false;
}

double monotonic_ms() {
  struct timespec ts {};
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return static_cast<double>(ts.tv_sec) * 1000.0 +
         static_cast<double>(ts.tv_nsec) / 1000000.0;
}

void perf_trace(const char* phase, double dur_ms, const std::string& extra = "") {
  const char* target = getenv("EMOON_PERF_TRACE");
  if (target == nullptr || target[0] == '\0') {
    return;
  }
  char line[1024];
  int n = 0;
  if (extra.empty()) {
    n = snprintf(line, sizeof(line),
                 "{\"pid\":%ld,\"ts_ms\":%.3f,\"phase\":\"%s\",\"dur_ms\":%.3f}\n",
                 static_cast<long>(getpid()), monotonic_ms(), phase, dur_ms);
  } else {
    n = snprintf(line, sizeof(line),
                 "{\"pid\":%ld,\"ts_ms\":%.3f,\"phase\":\"%s\",\"dur_ms\":%.3f,%s}\n",
                 static_cast<long>(getpid()), monotonic_ms(), phase, dur_ms, extra.c_str());
  }
  if (n <= 0) {
    return;
  }
  const std::size_t len = static_cast<std::size_t>(
      n < static_cast<int>(sizeof(line)) ? n : static_cast<int>(sizeof(line)) - 1);
  if (std::strcmp(target, "stderr") == 0) {
    (void)write(STDERR_FILENO, line, len);
    return;
  }
  const int fd = open(target, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
  if (fd >= 0) {
    (void)write(fd, line, len);
    close(fd);
  }
}

class Fd {
 public:
  Fd() = default;
  explicit Fd(int fd) : fd_(fd) {}
  ~Fd() { reset(); }

  Fd(const Fd&) = delete;
  Fd& operator=(const Fd&) = delete;

  Fd(Fd&& other) noexcept : fd_(other.release()) {}
  Fd& operator=(Fd&& other) noexcept {
    if (this != &other) {
      reset(other.release());
    }
    return *this;
  }

  int get() const { return fd_; }
  explicit operator bool() const { return fd_ >= 0; }

  int release() {
    const int fd = fd_;
    fd_ = -1;
    return fd;
  }

  void reset(int fd = -1) {
    if (fd_ >= 0) {
      close(fd_);
    }
    fd_ = fd;
  }

 private:
  int fd_ = -1;
};

bool write_all(int fd, const void* data, std::size_t size, std::string* error) {
  const auto* bytes = static_cast<const unsigned char*>(data);
  std::size_t written = 0;
  while (written < size) {
    ssize_t count;
    do {
      count = write(fd, bytes + written, size - written);
    } while (count < 0 && errno == EINTR);
    if (count < 0) {
      return fail(error, errno_message("write extracted file", errno));
    }
    if (count == 0) {
      return fail(error, "write extracted file returned zero bytes");
    }
    written += static_cast<std::size_t>(count);
  }
  return true;
}

bool pread_all(int fd,
               void* data,
               std::size_t size,
               std::uint64_t offset,
               const std::string& operation,
               std::string* error) {
  auto* bytes = static_cast<unsigned char*>(data);
  std::size_t completed = 0;
  while (completed < size) {
    if (offset > static_cast<std::uint64_t>(std::numeric_limits<off_t>::max())) {
      return fail(error, operation + ": offset exceeds off_t");
    }
    ssize_t count;
    do {
      count = pread(fd, bytes + completed, size - completed, static_cast<off_t>(offset));
    } while (count < 0 && errno == EINTR);
    if (count < 0) {
      return fail(error, errno_message(operation, errno));
    }
    if (count == 0) {
      return fail(error, operation + ": unexpected end of file");
    }
    completed += static_cast<std::size_t>(count);
    offset += static_cast<std::uint64_t>(count);
  }
  return true;
}

bool fsync_fd(int fd, const std::string& operation, std::string* error) {
  int result;
  do {
    result = fsync(fd);
  } while (result != 0 && errno == EINTR);
  if (result != 0) {
    return fail(error, errno_message(operation, errno));
  }
  return true;
}

bool is_fd_pressure(int error_number) {
  return error_number == EMFILE || error_number == ENFILE;
}

std::size_t initial_fsync_batch_capacity() {
  constexpr std::size_t desired = 64;
  struct rlimit limit {};
  if (getrlimit(RLIMIT_NOFILE, &limit) != 0 || limit.rlim_cur == RLIM_INFINITY) {
    return desired;
  }
  constexpr rlim_t reserved = 32;
  if (limit.rlim_cur <= reserved) {
    return 1;
  }
  const rlim_t available = limit.rlim_cur - reserved;
  return static_cast<std::size_t>(
      std::min<rlim_t>(available, static_cast<rlim_t>(desired)));
}

class FsyncBatch {
 public:
  explicit FsyncBatch(std::size_t capacity)
      : capacity_(std::max<std::size_t>(1, capacity)) {
    pending_.reserve(capacity_);
  }

  bool empty() const { return pending_.empty(); }

  void reduce_capacity() {
    capacity_ = std::max<std::size_t>(1, capacity_ / 2);
  }

  bool add(Fd fd, const std::string& operation, std::string* error) {
    pending_.push_back(Pending{std::move(fd), operation});
    if (pending_.size() < capacity_) {
      return true;
    }
    return flush(error);
  }

  bool flush(std::string* error) {
    for (Pending& pending : pending_) {
      if (!fsync_fd(pending.fd.get(), pending.operation, error)) {
        pending_.clear();
        return false;
      }
    }
    pending_.clear();
    return true;
  }

 private:
  struct Pending {
    Fd fd;
    std::string operation;
  };

  std::vector<Pending> pending_;
  std::size_t capacity_;
};

std::vector<std::string> split_relative_path(const std::string& path) {
  std::vector<std::string> components;
  std::size_t start = 0;
  while (start <= path.size()) {
    const std::size_t slash = path.find('/', start);
    if (slash == std::string::npos) {
      components.push_back(path.substr(start));
      break;
    }
    components.push_back(path.substr(start, slash - start));
    start = slash + 1;
  }
  return components;
}

bool normalize_absolute_path(const std::string& input, std::string* output) {
  if (input.empty() || input.front() != '/') {
    return false;
  }
  std::vector<std::string> components;
  std::size_t position = 0;
  while (position < input.size()) {
    while (position < input.size() && input[position] == '/') {
      ++position;
    }
    const std::size_t start = position;
    while (position < input.size() && input[position] != '/') {
      ++position;
    }
    if (position == start) {
      continue;
    }
    const std::string component = input.substr(start, position - start);
    if (component == "." || component == ".." || component.find('\0') != std::string::npos) {
      return false;
    }
    components.push_back(component);
  }

  *output = "/";
  for (std::size_t index = 0; index < components.size(); ++index) {
    if (index != 0) {
      output->push_back('/');
    }
    output->append(components[index]);
  }
  return true;
}

Fd open_absolute_directory_no_symlinks(const std::string& path, std::string* error) {
  std::string normalized;
  if (!normalize_absolute_path(path, &normalized)) {
    fail(error, "cache path must be absolute and must not contain traversal components");
    return Fd();
  }

  Fd current(open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC));
  if (!current) {
    fail(error, errno_message("open filesystem root", errno));
    return Fd();
  }
  if (normalized == "/") {
    return current;
  }

  std::vector<std::string> components = split_relative_path(normalized.substr(1));
  for (const std::string& component : components) {
    int next_fd = openat(current.get(), component.c_str(),
                         O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (next_fd < 0 && errno == ENOENT) {
      if (mkdirat(current.get(), component.c_str(), 0700) != 0 && errno != EEXIST) {
        fail(error, errno_message("create cache directory component " + component, errno));
        return Fd();
      }
      next_fd = openat(current.get(), component.c_str(),
                       O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    }
    if (next_fd < 0) {
      fail(error, errno_message("open cache directory component " + component, errno));
      return Fd();
    }
    current.reset(next_fd);
  }
  return current;
}

bool verify_private_directory_fd(int fd, const std::string& name, std::string* error) {
  struct stat status {};
  if (fstat(fd, &status) != 0) {
    return fail(error, errno_message("fstat cache directory " + name, errno));
  }
  if (!S_ISDIR(status.st_mode)) {
    return fail(error, "cache component is not a directory: " + name);
  }
  if (status.st_uid != geteuid()) {
    return fail(error, "cache component is not owned by the current user: " + name);
  }
  if ((status.st_mode & 0777) != 0700 && fchmod(fd, 0700) != 0) {
    return fail(error, errno_message("make cache directory private " + name, errno));
  }
  return true;
}

Fd ensure_private_child_directory(int parent_fd,
                                  const std::string& name,
                                  std::string* error) {
  for (int attempt = 0; attempt < 4; ++attempt) {
    const int fd = openat(parent_fd, name.c_str(),
                          O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd >= 0) {
      Fd child(fd);
      if (!verify_private_directory_fd(child.get(), name, error)) {
        return Fd();
      }
      return child;
    }

    const int open_error = errno;
    if (open_error == ENOENT) {
      if (mkdirat(parent_fd, name.c_str(), 0700) != 0 && errno != EEXIST) {
        fail(error, errno_message("create private cache directory " + name, errno));
        return Fd();
      }
      if (fsync(parent_fd) != 0) {
        fail(error, errno_message("fsync cache parent directory", errno));
        return Fd();
      }
      continue;
    }
    if (open_error == ELOOP || open_error == ENOTDIR) {
      if (unlinkat(parent_fd, name.c_str(), 0) != 0) {
        fail(error, errno_message("remove non-directory cache component " + name, errno));
        return Fd();
      }
      if (fsync(parent_fd) != 0) {
        fail(error, errno_message("fsync cache parent directory", errno));
        return Fd();
      }
      continue;
    }
    fail(error, errno_message("open private cache directory " + name, open_error));
    return Fd();
  }
  fail(error, "could not stabilize private cache directory " + name);
  return Fd();
}

bool remove_tree_at(int parent_fd, const std::string& name, unsigned int depth = 0) {
  if (depth > kMaxPathDepth + 8) {
    return false;
  }

  struct stat status {};
  if (fstatat(parent_fd, name.c_str(), &status, AT_SYMLINK_NOFOLLOW) != 0) {
    return errno == ENOENT;
  }
  if (!S_ISDIR(status.st_mode)) {
    return unlinkat(parent_fd, name.c_str(), 0) == 0 || errno == ENOENT;
  }

  Fd directory(openat(parent_fd, name.c_str(),
                      O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC));
  if (!directory) {
    return unlinkat(parent_fd, name.c_str(), 0) == 0 || errno == ENOENT;
  }

  const int duplicated = fcntl(directory.get(), F_DUPFD_CLOEXEC, 3);
  if (duplicated < 0) {
    return false;
  }
  DIR* stream = fdopendir(duplicated);
  if (stream == nullptr) {
    close(duplicated);
    return false;
  }

  bool ok = true;
  std::vector<std::string> children;
  for (;;) {
    errno = 0;
    dirent* item = readdir(stream);
    if (item == nullptr) {
      if (errno != 0) {
        ok = false;
      }
      break;
    }
    const std::string child(item->d_name);
    if (child != "." && child != "..") {
      children.push_back(child);
    }
  }
  closedir(stream);
  for (const std::string& child : children) {
    if (!remove_tree_at(directory.get(), child, depth + 1)) {
      ok = false;
      break;
    }
  }
  directory.reset();
  if (!ok) {
    return false;
  }
  return unlinkat(parent_fd, name.c_str(), AT_REMOVEDIR) == 0 || errno == ENOENT;
}

std::string random_token() {
  const auto now = static_cast<std::uint64_t>(
      std::chrono::high_resolution_clock::now().time_since_epoch().count());
  std::uint64_t value = now ^ (static_cast<std::uint64_t>(getpid()) << 32U);
  std::mt19937_64 engine(value);
  value = engine();
  static constexpr char digits[] = "0123456789abcdef";
  std::string out(16, '0');
  for (int index = 15; index >= 0; --index) {
    out[static_cast<std::size_t>(index)] = digits[value & 0x0fU];
    value >>= 4U;
  }
  return out;
}

struct Container {
  Footer footer;
  std::vector<ManifestEntry> entries;
};

enum class LoadResult {
  absent,
  invalid,
  ok,
};

LoadResult load_container(int executable_fd, Container* container, std::string* error) {
  struct stat status {};
  if (fstat(executable_fd, &status) != 0) {
    fail(error, errno_message("fstat /proc/self/exe", errno));
    return LoadResult::invalid;
  }
  if (!S_ISREG(status.st_mode) || status.st_size < 0) {
    fail(error, "/proc/self/exe is not a regular executable file");
    return LoadResult::invalid;
  }
  const std::uint64_t file_size = static_cast<std::uint64_t>(status.st_size);
  if (file_size < kFooterLength) {
    return LoadResult::absent;
  }

  std::array<std::uint8_t, kFooterLength> footer_bytes{};
  if (!pread_all(executable_fd, footer_bytes.data(), footer_bytes.size(),
                 file_size - kFooterLength, "read packed footer", error)) {
    return LoadResult::invalid;
  }
  if (!std::equal(kFooterMagic.begin(), kFooterMagic.end(), footer_bytes.data())) {
    // The supported Linux x86-64 linker places the section table last.
    // Never treat an overlay with a damaged or missing footer as a bare runtime.
    Elf64_Ehdr elf{};
    if (!pread_all(executable_fd, &elf, sizeof elf, 0, "read ELF header", error) ||
        std::memcmp(elf.e_ident, ELFMAG, SELFMAG) != 0 ||
        elf.e_ident[EI_CLASS] != ELFCLASS64 || elf.e_ident[EI_DATA] != ELFDATA2LSB ||
        elf.e_shentsize != sizeof(Elf64_Shdr) || elf.e_shnum == 0 ||
        elf.e_shoff > file_size ||
        file_size - elf.e_shoff != sizeof(Elf64_Shdr) * elf.e_shnum) {
      fail(error, "unexpected ELF extent or missing packed footer");
      return LoadResult::invalid;
    }
    return LoadResult::absent;
  }
  if (!decode_footer(footer_bytes, &container->footer, error) ||
      !validate_footer_geometry(container->footer, file_size, error)) {
    return LoadResult::invalid;
  }

  if (container->footer.manifest_length >
      static_cast<std::uint64_t>(std::numeric_limits<std::size_t>::max())) {
    fail(error, "manifest length exceeds addressable memory");
    return LoadResult::invalid;
  }
  std::vector<std::uint8_t> manifest_bytes(
      static_cast<std::size_t>(container->footer.manifest_length));
  if (!pread_all(executable_fd, manifest_bytes.data(), manifest_bytes.size(),
                 container->footer.manifest_offset, "read packed manifest", error)) {
    return LoadResult::invalid;
  }
  const Sha256Digest manifest_hash = sha256_bytes(manifest_bytes.data(), manifest_bytes.size());
  if (!digest_equal(manifest_hash, container->footer.manifest_sha256)) {
    fail(error, "packed manifest SHA-256 mismatch");
    return LoadResult::invalid;
  }
  if (!decode_manifest(manifest_bytes, container->footer.payload_length,
                       container->footer.entry_count, &container->entries, error)) {
    return LoadResult::invalid;
  }
  return LoadResult::ok;
}

bool cache_base_from_environment(std::string* base, std::string* error) {
  const char* xdg = getenv("XDG_CACHE_HOME");
  std::string selected;
  if (xdg != nullptr && xdg[0] != '\0') {
    selected = xdg;
  } else {
    const char* home = getenv("HOME");
    if (home == nullptr || home[0] == '\0') {
      return fail(error, "neither XDG_CACHE_HOME nor HOME is set");
    }
    selected = std::string(home) + "/.cache";
  }
  if (!normalize_absolute_path(selected, base)) {
    return fail(error, "cache path must be absolute and must not contain traversal components");
  }
  return true;
}

bool cleanup_stale_staging(int base_fd, const std::string& key) {
  const int duplicated = fcntl(base_fd, F_DUPFD_CLOEXEC, 3);
  if (duplicated < 0) {
    return false;
  }
  DIR* stream = fdopendir(duplicated);
  if (stream == nullptr) {
    close(duplicated);
    return false;
  }
  const std::string prefix = ".tmp-" + key + "-";
  bool ok = true;
  std::vector<std::string> stale_names;
  for (;;) {
    errno = 0;
    dirent* item = readdir(stream);
    if (item == nullptr) {
      if (errno != 0) {
        ok = false;
      }
      break;
    }
    const std::string name(item->d_name);
    if (name.compare(0, prefix.size(), prefix) == 0) {
      stale_names.push_back(name);
    }
  }
  closedir(stream);
  for (const std::string& name : stale_names) {
    if (!remove_tree_at(base_fd, name)) {
      ok = false;
      break;
    }
  }
  return ok;
}

struct StagingCleanup {
  int parent_fd = -1;
  std::string name;
  bool active = false;

  ~StagingCleanup() {
    if (active && parent_fd >= 0) {
      remove_tree_at(parent_fd, name);
    }
  }
};

Fd create_staging_directory(int base_fd,
                            const std::string& key,
                            std::string* staging_name,
                            std::string* error) {
  for (int attempt = 0; attempt < 100; ++attempt) {
    const std::string name = ".tmp-" + key + "-" + std::to_string(getpid()) + "-" + random_token();
    if (mkdirat(base_fd, name.c_str(), 0700) != 0) {
      if (errno == EEXIST) {
        continue;
      }
      fail(error, errno_message("create extraction staging directory", errno));
      return Fd();
    }
    if (fsync(base_fd) != 0) {
      const int saved = errno;
      remove_tree_at(base_fd, name);
      fail(error, errno_message("fsync extraction staging parent", saved));
      return Fd();
    }
    const int fd = openat(base_fd, name.c_str(),
                          O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd >= 0) {
      *staging_name = name;
      return Fd(fd);
    }
    const int saved = errno;
    unlinkat(base_fd, name.c_str(), AT_REMOVEDIR);
    fail(error, errno_message("open extraction staging directory", saved));
    return Fd();
  }
  fail(error, "could not allocate a unique extraction staging directory");
  return Fd();
}

Fd open_output_parent(int staging_fd,
                      const std::string& path,
                      bool* fd_pressure_failure,
                      std::string* error) {
  *fd_pressure_failure = false;
  const std::vector<std::string> components = split_relative_path(path);
  if (components.size() < 2) {
    const int duplicated = fcntl(staging_fd, F_DUPFD_CLOEXEC, 3);
    if (duplicated < 0) {
      const int saved = errno;
      *fd_pressure_failure = is_fd_pressure(saved);
      fail(error, errno_message("duplicate staging directory descriptor", saved));
      return Fd();
    }
    return Fd(duplicated);
  }

  int current_raw = fcntl(staging_fd, F_DUPFD_CLOEXEC, 3);
  if (current_raw < 0) {
    const int saved = errno;
    *fd_pressure_failure = is_fd_pressure(saved);
    fail(error, errno_message("duplicate staging directory descriptor", saved));
    return Fd();
  }
  Fd current(current_raw);

  for (std::size_t index = 0; index + 1 < components.size(); ++index) {
    const std::string& component = components[index];
    int next = openat(current.get(), component.c_str(),
                      O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (next < 0 && errno == ENOENT) {
      if (mkdirat(current.get(), component.c_str(), 0700) != 0 && errno != EEXIST) {
        fail(error, errno_message("create extraction directory " + component, errno));
        return Fd();
      }
      next = openat(current.get(), component.c_str(),
                    O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    }
    if (next < 0) {
      const int saved = errno;
      *fd_pressure_failure = is_fd_pressure(saved);
      fail(error, errno_message("open extraction directory " + component, saved));
      return Fd();
    }
    struct stat status {};
    if (fstat(next, &status) != 0 || !S_ISDIR(status.st_mode) || status.st_uid != geteuid()) {
      close(next);
      fail(error, "extraction directory is unsafe: " + component);
      return Fd();
    }
    if ((status.st_mode & 0777) != 0700 && fchmod(next, 0700) != 0) {
      close(next);
      fail(error, errno_message("make extraction directory private " + component, errno));
      return Fd();
    }
    current.reset(next);
  }
  return current;
}

bool collect_directory_fsyncs(Fd directory,
                              const std::string& logical_path,
                              FsyncBatch* sync_batch,
                              unsigned int depth,
                              bool* fd_pressure_failure,
                              std::string* error) {
  if (depth > kMaxPathDepth) {
    return fail(error, "extraction tree exceeds maximum depth");
  }
  const int duplicated = fcntl(directory.get(), F_DUPFD_CLOEXEC, 3);
  if (duplicated < 0) {
    const int saved = errno;
    *fd_pressure_failure = is_fd_pressure(saved);
    return fail(error, errno_message("duplicate extraction directory descriptor", saved));
  }
  DIR* stream = fdopendir(duplicated);
  if (stream == nullptr) {
    close(duplicated);
    return fail(error, errno_message("open extraction directory stream", errno));
  }

  bool ok = true;
  std::string local_error;
  std::vector<std::string> child_directories;
  for (;;) {
    errno = 0;
    dirent* item = readdir(stream);
    if (item == nullptr) {
      if (errno != 0) {
        local_error = errno_message("read extraction directory", errno);
        ok = false;
      }
      break;
    }
    const std::string name(item->d_name);
    if (name == "." || name == "..") {
      continue;
    }
    const std::string child = logical_path.empty() ? name : logical_path + "/" + name;
    struct stat status {};
    if (fstatat(directory.get(), name.c_str(), &status, AT_SYMLINK_NOFOLLOW) != 0) {
      const int saved = errno;
      local_error = errno_message("inspect extraction path " + child, saved);
      ok = false;
      break;
    }
    if (S_ISDIR(status.st_mode)) {
      child_directories.push_back(name);
      continue;
    }
    if (!S_ISREG(status.st_mode)) {
      local_error = "extraction tree contains a symlink or non-regular object: " + child;
      ok = false;
      break;
    }
  }
  closedir(stream);
  if (!ok) {
    return fail(error, local_error);
  }

  for (const std::string& child : child_directories) {
    const int child_raw = openat(directory.get(), child.c_str(),
                                 O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (child_raw < 0) {
      const int saved = errno;
      *fd_pressure_failure = is_fd_pressure(saved);
      fail(error, errno_message("open extraction directory " + child, saved));
      return false;
    }
    Fd child_directory(child_raw);
    const std::string child_path = logical_path.empty() ? child : logical_path + "/" + child;
    if (!collect_directory_fsyncs(std::move(child_directory), child_path, sync_batch,
                                  depth + 1, fd_pressure_failure, error)) {
      return false;
    }
  }

  const std::string display_path = logical_path.empty() ? std::string(".") : logical_path;
  return sync_batch->add(std::move(directory), "fsync extraction directory " + display_path,
                         error);
}

bool fsync_staging_directories(int staging_fd, FsyncBatch* sync_batch, std::string* error) {
  for (;;) {
    bool fd_pressure_failure = false;
    // A dup shares the offset consumed by readdir on a previous attempt.
    // Restart at the beginning even after descriptor pressure mid-scan.
    const int duplicated = openat(staging_fd, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    bool scanned = false;
    if (duplicated >= 0) {
      scanned = collect_directory_fsyncs(Fd(duplicated), "", sync_batch, 0,
                                         &fd_pressure_failure, error);
    } else {
      const int saved = errno;
      fd_pressure_failure = is_fd_pressure(saved);
      fail(error, errno_message("duplicate staging directory descriptor", saved));
    }
    if (scanned) {
      return sync_batch->flush(error);
    }
    if (!fd_pressure_failure || sync_batch->empty()) {
      return false;
    }
    if (!sync_batch->flush(error)) {
      return false;
    }
    sync_batch->reduce_capacity();
  }
}

Fd open_existing_file_no_symlinks(int root_fd,
                                  const std::string& path,
                                  std::string* error) {
  const std::vector<std::string> components = split_relative_path(path);
  int current_raw = fcntl(root_fd, F_DUPFD_CLOEXEC, 3);
  if (current_raw < 0) {
    fail(error, errno_message("duplicate cache directory descriptor", errno));
    return Fd();
  }
  Fd current(current_raw);
  for (std::size_t index = 0; index + 1 < components.size(); ++index) {
    const int next = openat(current.get(), components[index].c_str(),
                            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (next < 0) {
      fail(error, errno_message("open cached directory " + components[index], errno));
      return Fd();
    }
    current.reset(next);
  }
  const int file = openat(current.get(), components.back().c_str(),
                          O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
  if (file < 0) {
    fail(error, errno_message("open cached file " + path, errno));
    return Fd();
  }
  return Fd(file);
}

bool scan_cache_exactly(int directory_fd,
                        const std::string& logical_path,
                        const std::unordered_set<std::string>& expected_directories,
                        const std::unordered_set<std::string>& expected_files,
                        unsigned int depth,
                        std::string* error) {
  if (depth > kMaxPathDepth) {
    return fail(error, "cached tree exceeds maximum depth");
  }
  const int duplicated = fcntl(directory_fd, F_DUPFD_CLOEXEC, 3);
  if (duplicated < 0) {
    return fail(error, errno_message("duplicate cached directory descriptor", errno));
  }
  DIR* stream = fdopendir(duplicated);
  if (stream == nullptr) {
    close(duplicated);
    return fail(error, errno_message("open cached directory stream", errno));
  }

  bool ok = true;
  std::string local_error;
  for (;;) {
    errno = 0;
    dirent* item = readdir(stream);
    if (item == nullptr) {
      if (errno != 0) {
        local_error = errno_message("read cached directory", errno);
        ok = false;
      }
      break;
    }
    const std::string name(item->d_name);
    if (name == "." || name == "..") {
      continue;
    }
    const std::string child = logical_path.empty() ? name : logical_path + "/" + name;
    struct stat status {};
    if (fstatat(directory_fd, name.c_str(), &status, AT_SYMLINK_NOFOLLOW) != 0) {
      local_error = errno_message("inspect cached path " + child, errno);
      ok = false;
      break;
    }
    if (status.st_uid != geteuid()) {
      local_error = "cached path has wrong owner: " + child;
      ok = false;
      break;
    }
    if (S_ISDIR(status.st_mode)) {
      if ((status.st_mode & 0777) != 0700 || expected_directories.count(child) == 0) {
        local_error = "cached tree contains an unexpected or non-private directory: " + child;
        ok = false;
        break;
      }
      Fd child_directory(openat(directory_fd, name.c_str(),
                                O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC));
      if (!child_directory) {
        local_error = errno_message("open cached directory " + child, errno);
        ok = false;
        break;
      }
      if (!scan_cache_exactly(child_directory.get(), child, expected_directories,
                              expected_files, depth + 1, &local_error)) {
        ok = false;
        break;
      }
      continue;
    }
    if (S_ISREG(status.st_mode)) {
      if (expected_files.count(child) == 0) {
        local_error = "cached tree contains an unexpected file: " + child;
        ok = false;
        break;
      }
      continue;
    }
    local_error = "cached tree contains a symlink or non-regular object: " + child;
    ok = false;
    break;
  }
  closedir(stream);
  if (!ok) {
    return fail(error, local_error);
  }
  return true;
}

std::size_t unpack_worker_count(std::size_t entry_count) {
  if (entry_count < 32) {
    return 1;
  }
  struct rlimit limit {};
  if (getrlimit(RLIMIT_NOFILE, &limit) == 0 &&
      limit.rlim_cur != RLIM_INFINITY && limit.rlim_cur < 256) {
    return 1;
  }
  const unsigned int hw = std::thread::hardware_concurrency();
  const std::size_t threads = hw > 0 ? static_cast<std::size_t>(hw) : 4;
  return std::min<std::size_t>(std::max<std::size_t>(1, threads), 8);
}

void split_dir_and_leaf(const std::string& path, std::string* dir, std::string* leaf) {
  const std::size_t slash = path.rfind('/');
  if (slash == std::string::npos) {
    dir->clear();
    *leaf = path;
  } else {
    dir->assign(path, 0, slash);
    leaf->assign(path, slash + 1, std::string::npos);
  }
}

Fd open_existing_dir_no_symlinks(int root_fd,
                                 const std::string& dir_path,
                                 bool* fd_pressure_failure,
                                 std::string* error) {
  if (fd_pressure_failure != nullptr) {
    *fd_pressure_failure = false;
  }
  const int duplicated = fcntl(root_fd, F_DUPFD_CLOEXEC, 3);
  if (duplicated < 0) {
    const int saved = errno;
    if (fd_pressure_failure != nullptr) {
      *fd_pressure_failure = is_fd_pressure(saved);
    }
    fail(error, errno_message("duplicate directory descriptor", saved));
    return Fd();
  }
  Fd current(duplicated);
  if (dir_path.empty()) {
    return current;
  }
  const std::vector<std::string> components = split_relative_path(dir_path);
  for (const std::string& component : components) {
    const int next = openat(current.get(), component.c_str(),
                            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (next < 0) {
      const int saved = errno;
      if (fd_pressure_failure != nullptr) {
        *fd_pressure_failure = is_fd_pressure(saved);
      }
      fail(error, errno_message("open directory " + component, saved));
      return Fd();
    }
    current.reset(next);
  }
  return current;
}

class SingleDirFdCache {
 public:
  explicit SingleDirFdCache(int root_fd) : root_fd_(root_fd) {}

  int resolve(const std::string& dir_path, bool* fd_pressure_failure, std::string* error) {
    if (fd_pressure_failure != nullptr) {
      *fd_pressure_failure = false;
    }
    if (dir_path.empty()) {
      return root_fd_;
    }
    if (cached_fd_ && cached_path_ == dir_path) {
      return cached_fd_.get();
    }
    cached_fd_.reset();
    cached_path_.clear();
    Fd opened = open_existing_dir_no_symlinks(root_fd_, dir_path, fd_pressure_failure, error);
    if (!opened) {
      return -1;
    }
    cached_path_ = dir_path;
    cached_fd_ = std::move(opened);
    return cached_fd_.get();
  }

  void clear() {
    cached_fd_.reset();
    cached_path_.clear();
  }

 private:
  int root_fd_ = -1;
  std::string cached_path_;
  Fd cached_fd_;
};

bool ensure_staging_directories(int staging_fd,
                                const std::vector<ManifestEntry>& entries,
                                std::string* error) {
  std::unordered_set<std::string> created;
  created.reserve(entries.size() / 8 + 16);
  std::string last_dir;
  std::string dir;
  std::string leaf;
  for (const ManifestEntry& entry : entries) {
    split_dir_and_leaf(entry.path, &dir, &leaf);
    if (dir.empty() || dir == last_dir) {
      continue;
    }
    last_dir = dir;
    if (created.count(dir) != 0) {
      continue;
    }
    bool fd_pressure = false;
    Fd parent = open_output_parent(staging_fd, entry.path, &fd_pressure, error);
    if (!parent) {
      return false;
    }
    std::string prefix;
    const std::vector<std::string> parts = split_relative_path(dir);
    for (const std::string& part : parts) {
      prefix = prefix.empty() ? part : prefix + "/" + part;
      created.insert(prefix);
    }
  }
  return true;
}

bool validate_existing_cache(int root_fd,
                             const std::vector<ManifestEntry>& entries,
                             std::string* error) {
  struct stat root_status {};
  if (fstat(root_fd, &root_status) != 0 || !S_ISDIR(root_status.st_mode) ||
      root_status.st_uid != geteuid() || (root_status.st_mode & 0777) != 0700) {
    return fail(error, "cached distribution root is not a private user-owned directory");
  }

  std::unordered_set<std::string> expected_directories;
  std::unordered_set<std::string> expected_files;
  expected_files.reserve(entries.size());
  expected_directories.reserve(entries.size() / 8 + 16);
  for (const ManifestEntry& entry : entries) {
    expected_files.insert(entry.path);
    const std::vector<std::string> components = split_relative_path(entry.path);
    std::string prefix;
    for (std::size_t index = 0; index + 1 < components.size(); ++index) {
      prefix = prefix.empty() ? components[index] : prefix + "/" + components[index];
      expected_directories.insert(prefix);
    }
  }

  if (!scan_cache_exactly(root_fd, "", expected_directories, expected_files, 1, error)) {
    return false;
  }

  const uid_t expected_uid = geteuid();
  const std::size_t workers_count = unpack_worker_count(entries.size());
  constexpr std::size_t kChunkSize = 64;
  std::atomic<std::size_t> next_index{0};
  std::atomic<bool> failed{false};
  std::mutex error_mu;
  std::string first_error;

  auto worker_fn = [&]() {
    SingleDirFdCache dir_cache(root_fd);
    Sha256Stream stream;
    std::vector<unsigned char> buffer(64 * 1024);
    std::string dir;
    std::string leaf;
    std::string local_err;

    for (;;) {
      if (failed.load(std::memory_order_relaxed)) {
        return;
      }
      const std::size_t start = next_index.fetch_add(kChunkSize, std::memory_order_relaxed);
      if (start >= entries.size()) {
        return;
      }
      const std::size_t end = std::min(start + kChunkSize, entries.size());
      for (std::size_t idx = start; idx < end; ++idx) {
        if (failed.load(std::memory_order_relaxed)) {
          return;
        }
        const ManifestEntry& entry = entries[idx];
        split_dir_and_leaf(entry.path, &dir, &leaf);
        const int parent_fd = dir_cache.resolve(dir, nullptr, &local_err);
        if (parent_fd < 0) {
          std::lock_guard<std::mutex> lock(error_mu);
          if (!failed.exchange(true)) {
            first_error = local_err;
          }
          return;
        }
        const int raw = openat(parent_fd, leaf.c_str(), O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
        if (raw < 0) {
          std::lock_guard<std::mutex> lock(error_mu);
          if (!failed.exchange(true)) {
            first_error = errno_message("open cached file " + entry.path, errno);
          }
          return;
        }
        Fd file(raw);
        struct stat status {};
        if (fstat(file.get(), &status) != 0 || !S_ISREG(status.st_mode)) {
          std::lock_guard<std::mutex> lock(error_mu);
          if (!failed.exchange(true)) {
            first_error = "cached path is not a regular file: " + entry.path;
          }
          return;
        }
        if (status.st_uid != expected_uid || status.st_nlink != 1 ||
            static_cast<std::uint64_t>(status.st_size) != entry.size ||
            (status.st_mode & 0777) != (entry.executable ? 0700 : 0600)) {
          std::lock_guard<std::mutex> lock(error_mu);
          if (!failed.exchange(true)) {
            first_error = "cached file metadata mismatch: " + entry.path;
          }
          return;
        }
        Sha256Digest actual{};
        if (!sha256_fd_range_with_scratch(file.get(), 0, entry.size, &stream, &buffer,
                                          &actual, &local_err)) {
          std::lock_guard<std::mutex> lock(error_mu);
          if (!failed.exchange(true)) {
            first_error = local_err;
          }
          return;
        }
        if (!digest_equal(actual, entry.sha256)) {
          std::lock_guard<std::mutex> lock(error_mu);
          if (!failed.exchange(true)) {
            first_error = "cached file SHA-256 mismatch: " + entry.path;
          }
          return;
        }
      }
    }
  };

  if (workers_count <= 1) {
    worker_fn();
  } else {
    std::vector<std::thread> workers;
    workers.reserve(workers_count);
    for (std::size_t t = 0; t < workers_count; ++t) {
      workers.emplace_back(worker_fn);
    }
    for (std::thread& worker : workers) {
      worker.join();
    }
  }

  if (failed.load(std::memory_order_acquire)) {
    return fail(error, first_error);
  }
  return true;
}

struct ZstdDecompressionContext {
  ZstdDecompressionContext() : context(ZSTD_createDCtx()) {}
  ~ZstdDecompressionContext() {
    if (context != nullptr) {
      ZSTD_freeDCtx(context);
    }
  }
  ZSTD_DCtx* context = nullptr;
};

bool zstd_failed(std::size_t code) {
  return ZSTD_isError(code) != 0;
}

std::string zstd_error(const std::string& operation, std::size_t code) {
  return operation + ": " + ZSTD_getErrorName(code);
}

bool decompress_entry_reused(int executable_fd,
                             const Footer& footer,
                             const ManifestEntry& entry,
                             int output_fd,
                             ZSTD_DCtx* dctx,
                             Sha256Stream* plain_hash,
                             std::vector<unsigned char>* compressed,
                             std::vector<unsigned char>* plain,
                             std::string* error) {
  std::size_t reset_code = ZSTD_DCtx_reset(dctx, ZSTD_reset_session_only);
  if (zstd_failed(reset_code)) {
    return fail(error, zstd_error("zstd reset decompression context", reset_code));
  }
  if (!plain_hash->reset()) {
    return fail(error, "failed to initialize file SHA-256 context");
  }

  std::uint64_t input_position = footer.payload_offset + entry.compressed_offset;
  if (entry.compressed_length < 4) {
    return fail(error, "compressed zstd frame is shorter than its magic: " + entry.path);
  }
  constexpr std::array<unsigned char, 4> kZstdMagic{0x28, 0xb5, 0x2f, 0xfd};
  std::uint64_t remaining = entry.compressed_length;
  std::uint64_t produced = 0;
  bool frame_finished = false;
  bool checked_magic = false;

  while (remaining > 0) {
    if (frame_finished) {
      return fail(error, "zstd frame ends before the recorded compressed extent");
    }
    const std::size_t wanted = static_cast<std::size_t>(
        std::min<std::uint64_t>(remaining, compressed->size()));
    if (!pread_all(executable_fd, compressed->data(), wanted, input_position,
                   "read compressed payload", error)) {
      return false;
    }
    if (!checked_magic) {
      if (wanted < 4 || std::memcmp(compressed->data(), kZstdMagic.data(), 4) != 0) {
        return fail(error, "compressed extent is not a regular zstd frame: " + entry.path);
      }
      checked_magic = true;
    }
    input_position += wanted;
    remaining -= wanted;

    ZSTD_inBuffer in{compressed->data(), wanted, 0};
    for (;;) {
      ZSTD_outBuffer out{plain->data(), plain->size(), 0};
      const std::size_t input_before = in.pos;
      const std::size_t code = ZSTD_decompressStream(dctx, &out, &in);
      if (zstd_failed(code)) {
        return fail(error, zstd_error("zstd decompress", code));
      }
      if (out.pos > entry.size - produced) {
        return fail(error, "decompressed file exceeds manifest size: " + entry.path);
      }
      if (out.pos != 0) {
        if (!write_all(output_fd, plain->data(), out.pos, error)) {
          return false;
        }
        if (!plain_hash->update(plain->data(), out.pos)) {
          return fail(error, "file SHA-256 update failed");
        }
        produced += out.pos;
      }
      if (code == 0) {
        frame_finished = true;
        if (in.pos != in.size || remaining != 0) {
          return fail(error, "compressed extent contains bytes after the zstd frame");
        }
        break;
      }
      if (input_before < in.size && in.pos == input_before && out.pos == 0) {
        return fail(error, "zstd decompression made no progress");
      }
      if (in.pos == in.size && out.pos == 0) {
        break;
      }
    }
  }

  if (!frame_finished) {
    return fail(error, "compressed payload contains a truncated zstd frame: " + entry.path);
  }
  if (produced != entry.size) {
    return fail(error, "decompressed file size mismatch: " + entry.path);
  }
  Sha256Digest actual{};
  if (!plain_hash->finish(&actual)) {
    return fail(error, "file SHA-256 finalization failed");
  }
  if (!digest_equal(actual, entry.sha256)) {
    return fail(error, "decompressed file SHA-256 mismatch: " + entry.path);
  }
  if (fchmod(output_fd, entry.executable ? 0700 : 0600) != 0) {
    return fail(error, errno_message("set extracted file permissions", errno));
  }
  return true;
}

bool extract_all(int executable_fd,
                 const Container& container,
                 int staging_fd,
                 std::string* error) {
  if (!ensure_staging_directories(staging_fd, container.entries, error)) {
    return false;
  }

  Sha256Digest payload_actual{};
  std::string payload_error;
  bool payload_ok = false;
  std::thread payload_thread([&]() {
    payload_ok = sha256_fd_range(executable_fd, container.footer.payload_offset,
                                 container.footer.payload_length, &payload_actual,
                                 &payload_error);
  });

  const std::size_t workers_count = unpack_worker_count(container.entries.size());
  const std::size_t total_batch_cap = initial_fsync_batch_capacity();
  const std::size_t per_worker_batch_cap =
      std::max<std::size_t>(1, total_batch_cap / workers_count);
  constexpr std::size_t kChunkSize = 64;

  std::atomic<std::size_t> next_index{0};
  std::atomic<bool> failed{false};
  std::mutex error_mu;
  std::string first_error;

  auto worker_fn = [&]() {
    ZstdDecompressionContext decompression;
    if (decompression.context == nullptr) {
      std::lock_guard<std::mutex> lock(error_mu);
      if (!failed.exchange(true)) {
        first_error = "failed to allocate zstd decompression context";
      }
      return;
    }
    Sha256Stream plain_hash;
    std::vector<unsigned char> compressed(128 * 1024);
    std::vector<unsigned char> plain(ZSTD_DStreamOutSize());
    SingleDirFdCache dir_cache(staging_fd);
    FsyncBatch sync_batch(per_worker_batch_cap);
    std::string dir;
    std::string leaf;
    std::string local_err;

    for (;;) {
      if (failed.load(std::memory_order_relaxed)) {
        return;
      }
      const std::size_t start = next_index.fetch_add(kChunkSize, std::memory_order_relaxed);
      if (start >= container.entries.size()) {
        break;
      }
      const std::size_t end = std::min(start + kChunkSize, container.entries.size());
      for (std::size_t idx = start; idx < end; ++idx) {
        if (failed.load(std::memory_order_relaxed)) {
          return;
        }
        const ManifestEntry& entry = container.entries[idx];
        split_dir_and_leaf(entry.path, &dir, &leaf);
        int parent_fd = -1;
        for (;;) {
          bool fd_pressure = false;
          parent_fd = dir_cache.resolve(dir, &fd_pressure, &local_err);
          if (parent_fd >= 0 || !fd_pressure || sync_batch.empty()) {
            break;
          }
          if (!sync_batch.flush(&local_err)) {
            std::lock_guard<std::mutex> lock(error_mu);
            if (!failed.exchange(true)) {
              first_error = local_err;
            }
            return;
          }
          sync_batch.reduce_capacity();
        }
        if (parent_fd < 0) {
          std::lock_guard<std::mutex> lock(error_mu);
          if (!failed.exchange(true)) {
            first_error = local_err;
          }
          return;
        }

        int output_raw = -1;
        int output_error = 0;
        for (;;) {
          output_raw = openat(parent_fd, leaf.c_str(),
                              O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                              entry.executable ? 0700 : 0600);
          if (output_raw >= 0) {
            break;
          }
          output_error = errno;
          if (!is_fd_pressure(output_error) || sync_batch.empty()) {
            break;
          }
          if (!sync_batch.flush(&local_err)) {
            std::lock_guard<std::mutex> lock(error_mu);
            if (!failed.exchange(true)) {
              first_error = local_err;
            }
            return;
          }
          sync_batch.reduce_capacity();
        }
        if (output_raw < 0) {
          std::lock_guard<std::mutex> lock(error_mu);
          if (!failed.exchange(true)) {
            first_error = errno_message("create extracted file " + entry.path, output_error);
          }
          return;
        }

        Fd output(output_raw);
        if (!decompress_entry_reused(executable_fd, container.footer, entry, output.get(),
                                     decompression.context, &plain_hash, &compressed, &plain,
                                     &local_err)) {
          std::lock_guard<std::mutex> lock(error_mu);
          if (!failed.exchange(true)) {
            first_error = local_err;
          }
          return;
        }
        if (!sync_batch.add(std::move(output), "fsync extracted file " + entry.path, &local_err)) {
          std::lock_guard<std::mutex> lock(error_mu);
          if (!failed.exchange(true)) {
            first_error = local_err;
          }
          return;
        }
      }
    }

    dir_cache.clear();
    if (!sync_batch.flush(&local_err)) {
      std::lock_guard<std::mutex> lock(error_mu);
      if (!failed.exchange(true)) {
        first_error = local_err;
      }
    }
  };

  if (workers_count <= 1) {
    worker_fn();
  } else {
    std::vector<std::thread> workers;
    workers.reserve(workers_count);
    for (std::size_t t = 0; t < workers_count; ++t) {
      workers.emplace_back(worker_fn);
    }
    for (std::thread& worker : workers) {
      worker.join();
    }
  }

  payload_thread.join();

  if (failed.load(std::memory_order_acquire)) {
    return fail(error, first_error);
  }
  if (!payload_ok) {
    return fail(error, payload_error);
  }
  if (!digest_equal(payload_actual, container.footer.payload_sha256)) {
    return fail(error, "compressed payload SHA-256 mismatch");
  }
  FsyncBatch dir_sync_batch(total_batch_cap);
  return fsync_staging_directories(staging_fd, &dir_sync_batch, error);
}

bool unpack_container(int executable_fd,
                      const Container& container,
                      std::string* distribution_root,
                      std::string* error) {
  std::string cache_base;
  if (!cache_base_from_environment(&cache_base, error)) {
    return false;
  }
  Fd cache_root = open_absolute_directory_no_symlinks(cache_base, error);
  if (!cache_root) {
    return false;
  }
  Fd emoon_directory = ensure_private_child_directory(cache_root.get(), "emoon", error);
  if (!emoon_directory) {
    return false;
  }
  Fd packed_directory = ensure_private_child_directory(emoon_directory.get(), "packed-v1", error);
  if (!packed_directory) {
    return false;
  }

  const std::string key = hex_digest(container.footer.manifest_sha256);
  const std::string final_name = key;
  const std::string lock_name = key + ".lock";
  int lock_raw = -1;
  for (int attempt = 0; attempt < 4; ++attempt) {
    lock_raw = openat(packed_directory.get(), lock_name.c_str(),
                      O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (lock_raw >= 0) {
      break;
    }
    if (errno == ELOOP || errno == ENOTDIR) {
      if (unlinkat(packed_directory.get(), lock_name.c_str(), 0) != 0) {
        return fail(error, errno_message("remove unsafe cache lock", errno));
      }
      continue;
    }
    return fail(error, errno_message("open cache lock", errno));
  }
  if (lock_raw < 0) {
    return fail(error, "could not create cache lock");
  }
  Fd lock_file(lock_raw);
  if (fchmod(lock_file.get(), 0600) != 0) {
    return fail(error, errno_message("make cache lock private", errno));
  }
  int flock_result;
  do {
    flock_result = flock(lock_file.get(), LOCK_EX);
  } while (flock_result != 0 && errno == EINTR);
  if (flock_result != 0) {
    return fail(error, errno_message("acquire cache lock", errno));
  }

  const std::string cache_prefix = cache_base == "/"
                                       ? "/emoon/packed-v1"
                                       : cache_base + "/emoon/packed-v1";
  const std::string final_path = cache_prefix + "/" + final_name;

  const double t_cache_start = monotonic_ms();
  bool final_exists = false;
  bool final_valid = false;
  Fd final_directory(openat(packed_directory.get(), final_name.c_str(),
                            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC));
  std::string validation_error;
  Sha256Digest warm_payload_actual{};
  std::string warm_payload_error;
  bool warm_payload_ok = false;
  if (final_directory) {
    final_exists = true;
    // Overlap full payload SHA-256 with parallel cache tree validation so warm
    // launches keep 100% fail-closed integrity without serializing both passes.
    std::thread warm_hash_thread([&]() {
      warm_payload_ok = sha256_fd_range(executable_fd, container.footer.payload_offset,
                                        container.footer.payload_length, &warm_payload_actual,
                                        &warm_payload_error);
    });
    final_valid = validate_existing_cache(final_directory.get(), container.entries,
                                          &validation_error);
    warm_hash_thread.join();
  } else if (errno != ENOENT) {
    final_exists = true;
  }
  perf_trace("unpack.cache_validate", monotonic_ms() - t_cache_start,
             std::string("\"exists\":") + (final_exists ? "true" : "false") +
                 ",\"valid\":" + (final_valid ? "true" : "false") +
                 ",\"entries\":" + std::to_string(container.entries.size()));

  if (final_valid) {
    if (!warm_payload_ok ||
        !digest_equal(warm_payload_actual, container.footer.payload_sha256)) {
      return fail(error, "cached payload SHA-256 mismatch");
    }
    *distribution_root = final_path;
    return true;
  }
  if (final_exists && !remove_tree_at(packed_directory.get(), final_name)) {
    return fail(error, "could not remove invalid cached distribution root");
  }

  cleanup_stale_staging(packed_directory.get(), key);

  std::string staging_name;
  Fd staging = create_staging_directory(packed_directory.get(), key, &staging_name, error);
  if (!staging) {
    return false;
  }
  StagingCleanup cleanup{packed_directory.get(), staging_name, true};

  const double t_extract_start = monotonic_ms();
  if (!extract_all(executable_fd, container, staging.get(), error)) {
    return false;
  }
  perf_trace("unpack.extract_all", monotonic_ms() - t_extract_start,
             "\"entries\":" + std::to_string(container.entries.size()) +
                 ",\"payload_bytes\":" + std::to_string(container.footer.payload_length));

  const double t_pub_start = monotonic_ms();
  std::string publish_error;
  if (renameat(packed_directory.get(), staging_name.c_str(),
               packed_directory.get(), final_name.c_str()) != 0) {
    publish_error = errno_message("atomically publish extracted distribution", errno);
    Fd raced_directory(openat(packed_directory.get(), final_name.c_str(),
                              O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC));
    if (raced_directory &&
        validate_existing_cache(raced_directory.get(), container.entries, &validation_error)) {
      *distribution_root = final_path;
      return true;
    }
    return fail(error, publish_error);
  }
  cleanup.active = false;
  if (!fsync_fd(packed_directory.get(), "fsync cache publish directory", error)) {
    return false;
  }
  perf_trace("unpack.publish", monotonic_ms() - t_pub_start);

  *distribution_root = final_path;
  return true;
}

int unpack_self_impl(char* root, std::size_t capacity) {
  if (root == nullptr || capacity == 0) {
    return -1;
  }
  root[0] = '\0';

  const double t_total_start = monotonic_ms();
  Fd executable(open("/proc/self/exe", O_RDONLY | O_CLOEXEC));
  if (!executable) {
    return -1;
  }

  const double t_load_start = monotonic_ms();
  Container container;
  std::string error;
  const LoadResult load_result = load_container(executable.get(), &container, &error);
  if (load_result == LoadResult::absent) {
    return 0;
  }
  if (load_result == LoadResult::invalid) {
    return -1;
  }
  perf_trace("unpack.load_container", monotonic_ms() - t_load_start,
             "\"entries\":" + std::to_string(container.entries.size()) +
                 ",\"manifest_bytes\":" + std::to_string(container.footer.manifest_length));

  std::string distribution_root;
  if (!unpack_container(executable.get(), container, &distribution_root, &error)) {
    return -1;
  }
  perf_trace("unpack.total", monotonic_ms() - t_total_start);
  if (distribution_root.size() + 1 > capacity) {
    return -1;
  }
  std::memcpy(root, distribution_root.c_str(), distribution_root.size() + 1);
  return 1;
}

bool decompress_entry_to_buffer(int executable_fd,
                                const Footer& footer,
                                const ManifestEntry& entry,
                                unsigned char* out_buf,
                                std::size_t capacity,
                                std::size_t* out_len,
                                std::string* error) {
  if (entry.size > static_cast<std::uint64_t>(capacity)) {
    return fail(error, "packed entry exceeds output buffer capacity: " + entry.path);
  }
  ZstdDecompressionContext decompression;
  if (decompression.context == nullptr) {
    return fail(error, "failed to allocate zstd decompression context");
  }
  Sha256Stream plain_hash;
  if (!plain_hash.valid()) {
    return fail(error, "failed to initialize file SHA-256 context");
  }
  std::vector<unsigned char> compressed(64 * 1024);
  std::vector<unsigned char> plain(ZSTD_DStreamOutSize());
  std::uint64_t input_position = footer.payload_offset + entry.compressed_offset;
  if (entry.compressed_length < 4) {
    return fail(error, "compressed zstd frame is shorter than its magic: " + entry.path);
  }
  std::array<unsigned char, 4> frame_magic{};
  if (!pread_all(executable_fd, frame_magic.data(), frame_magic.size(), input_position,
                 "read zstd frame magic", error)) {
    return false;
  }
  constexpr std::array<unsigned char, 4> kZstdMagic{0x28, 0xb5, 0x2f, 0xfd};
  if (frame_magic != kZstdMagic) {
    return fail(error, "compressed extent is not a regular zstd frame: " + entry.path);
  }
  std::uint64_t remaining = entry.compressed_length;
  std::uint64_t produced = 0;
  bool frame_finished = false;

  while (remaining > 0) {
    if (frame_finished) {
      return fail(error, "zstd frame ends before the recorded compressed extent");
    }
    const std::size_t wanted = static_cast<std::size_t>(
        std::min<std::uint64_t>(remaining, compressed.size()));
    if (!pread_all(executable_fd, compressed.data(), wanted, input_position,
                   "read compressed payload", error)) {
      return false;
    }
    input_position += wanted;
    remaining -= wanted;

    ZSTD_inBuffer in{compressed.data(), wanted, 0};
    for (;;) {
      ZSTD_outBuffer out{plain.data(), plain.size(), 0};
      const std::size_t input_before = in.pos;
      const std::size_t code = ZSTD_decompressStream(decompression.context, &out, &in);
      if (zstd_failed(code)) {
        return fail(error, zstd_error("zstd decompress", code));
      }
      if (out.pos > entry.size - produced) {
        return fail(error, "decompressed file exceeds manifest size: " + entry.path);
      }
      if (out.pos != 0) {
        std::memcpy(out_buf + produced, plain.data(), out.pos);
        if (!plain_hash.update(plain.data(), out.pos)) {
          return fail(error, "file SHA-256 update failed");
        }
        produced += out.pos;
      }
      if (code == 0) {
        frame_finished = true;
        if (in.pos != in.size || remaining != 0) {
          return fail(error, "compressed extent contains bytes after the zstd frame");
        }
        break;
      }
      if (input_before < in.size && in.pos == input_before && out.pos == 0) {
        return fail(error, "zstd decompression made no progress");
      }
      if (in.pos == in.size && out.pos == 0) {
        break;
      }
    }
  }

  if (!frame_finished || produced != entry.size) {
    return fail(error, "decompressed file size mismatch: " + entry.path);
  }
  Sha256Digest actual{};
  if (!plain_hash.finish(&actual) || !digest_equal(actual, entry.sha256)) {
    return fail(error, "decompressed file SHA-256 mismatch: " + entry.path);
  }
  *out_len = static_cast<std::size_t>(produced);
  return true;
}

int read_packed_entry_impl(const char* rel_path,
                           unsigned char* out,
                           std::size_t capacity,
                           std::size_t* out_len) {
  if (rel_path == nullptr || rel_path[0] == '\0' || out == nullptr || out_len == nullptr) {
    return -1;
  }
  *out_len = 0;

  Fd executable(open("/proc/self/exe", O_RDONLY | O_CLOEXEC));
  if (!executable) {
    return -1;
  }

  Container container;
  std::string error;
  const LoadResult load_result = load_container(executable.get(), &container, &error);
  if (load_result == LoadResult::absent) {
    return 0;
  }
  if (load_result == LoadResult::invalid) {
    return -1;
  }

  const std::string target(rel_path);
  for (const ManifestEntry& entry : container.entries) {
    if (entry.path == target) {
      if (!decompress_entry_to_buffer(executable.get(), container.footer, entry,
                                      out, capacity, out_len, &error)) {
        *out_len = 0;
        return -1;
      }
      return 1;
    }
  }
  return 0;
}

}  // namespace
}  // namespace emoon::packed

extern "C" int emoon_unpack_self(char* root, size_t capacity) {
  try {
    return emoon::packed::unpack_self_impl(root, capacity);
  } catch (...) {
    if (root != nullptr && capacity != 0) {
      root[0] = '\0';
    }
    return -1;
  }
}

extern "C" int emoon_packed_read_entry(const char* rel_path,
                                       unsigned char* out,
                                       size_t capacity,
                                       size_t* out_len) {
  try {
    return emoon::packed::read_packed_entry_impl(rel_path, out, capacity, out_len);
  } catch (...) {
    if (out_len != nullptr) {
      *out_len = 0;
    }
    return -1;
  }
}
