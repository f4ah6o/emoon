#include "pack_builder.h"

#include "hash_util.h"
#include "pack_format.h"

#include <zstd.h>

#include <cstdint>

#if __has_include(<linux/openat2.h>)
#include <linux/openat2.h>
#else
struct open_how {
  std::uint64_t flags;
  std::uint64_t mode;
  std::uint64_t resolve;
};
#define RESOLVE_NO_MAGICLINKS 0x02
#define RESOLVE_BENEATH 0x08
#endif

#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <limits>
#include <memory>
#include <mutex>
#include <random>
#include <string>
#include <thread>
#include <unordered_set>
#include <utility>
#include <vector>

#ifndef SYS_openat2
#ifdef __NR_openat2
#define SYS_openat2 __NR_openat2
#endif
#endif

namespace emoon::packed {
namespace {

bool fail(std::string* error, const std::string& message) {
  if (error != nullptr) {
    *error = message;
  }
  return false;
}

class Fd {
 public:
  Fd() = default;
  explicit Fd(int fd) : fd_(fd) {}
  ~Fd() { reset(); }

  Fd(const Fd&) = delete;
  Fd& operator=(const Fd&) = delete;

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

int openat2_kernel(int dirfd, const char* path, const struct open_how* how) {
#ifdef SYS_openat2
  return static_cast<int>(syscall(SYS_openat2, dirfd, path, how, sizeof(*how)));
#else
  (void)dirfd;
  (void)path;
  (void)how;
  errno = ENOSYS;
  return -1;
#endif
}

int open_resolved(int rootfd, const std::string& relative_path, std::uint64_t flags) {
  struct open_how how {};
  how.flags = flags;
  how.mode = 0;
  how.resolve = RESOLVE_BENEATH | RESOLVE_NO_MAGICLINKS;
  return openat2_kernel(rootfd, relative_path.c_str(), &how);
}

bool write_all(int fd, const void* data, std::size_t size, std::string* error) {
  const auto* bytes = static_cast<const unsigned char*>(data);
  std::size_t written = 0;
  while (written < size) {
    ssize_t count;
    do {
      count = write(fd, bytes + written, size - written);
    } while (count < 0 && errno == EINTR);
    if (count < 0) {
      return fail(error, errno_message("write", errno));
    }
    if (count == 0) {
      return fail(error, "write returned zero bytes");
    }
    written += static_cast<std::size_t>(count);
  }
  return true;
}

struct InodeId {
  dev_t device = 0;
  ino_t inode = 0;

  bool operator==(const InodeId& other) const {
    return device == other.device && inode == other.inode;
  }
};

struct ScannedFile {
  std::string path;
  bool executable = false;
};

struct ScanState {
  std::vector<ScannedFile> files;
  std::unordered_set<std::string> file_paths;
};

std::string join_relative(const std::string& parent, const std::string& name) {
  if (parent.empty()) {
    return name;
  }
  return parent + "/" + name;
}

std::string openat2_error(const std::string& path, int error_number) {
  std::string reason = errno_message("openat2", error_number);
  if (error_number == ELOOP) {
    reason += " (symbolic link loop)";
  } else if (error_number == ENOENT || error_number == ENOTDIR) {
    reason += " (dangling or missing symbolic link target)";
  } else if (error_number == EXDEV) {
    reason += " (symbolic link escapes the distribution root)";
  } else if (error_number == ENOSYS) {
    reason += " (openat2 requires Linux 5.6 or newer)";
  }
  return reason + ": " + path;
}

bool scan_directory(int rootfd,
                    const std::string& logical_path,
                    int directory_fd,
                    std::vector<InodeId>* active_directories,
                    ScanState* state,
                    std::uint64_t recursion_depth,
                    std::string* error) {
  if (recursion_depth > kMaxPathDepth) {
    return fail(error, "directory traversal exceeds maximum depth (possible symlink loop)");
  }

  const int duplicated = fcntl(directory_fd, F_DUPFD_CLOEXEC, 3);
  if (duplicated < 0) {
    return fail(error, errno_message("duplicate directory descriptor", errno));
  }
  DIR* directory = fdopendir(duplicated);
  if (directory == nullptr) {
    const int saved = errno;
    close(duplicated);
    return fail(error, errno_message("fdopendir", saved));
  }

  bool ok = true;
  std::string local_error;
  int readdir_error = 0;
  for (;;) {
    errno = 0;
    dirent* item = readdir(directory);
    if (item == nullptr) {
      readdir_error = errno;
      break;
    }
    const std::string name(item->d_name);
    if (name == "." || name == "..") {
      continue;
    }
    const std::string child = join_relative(logical_path, name);
    if (child.size() > kMaxPathLength) {
      local_error = "path exceeds 4096 bytes: " + child;
      ok = false;
      break;
    }

    Fd target(open_resolved(rootfd, child, O_PATH | O_CLOEXEC));
    if (!target) {
      local_error = openat2_error(child, errno);
      ok = false;
      break;
    }

    struct stat target_stat {};
    if (fstat(target.get(), &target_stat) != 0) {
      local_error = errno_message("fstat resolved path " + child, errno);
      ok = false;
      break;
    }

    if (S_ISDIR(target_stat.st_mode)) {
      const InodeId inode{target_stat.st_dev, target_stat.st_ino};
      if (std::find(active_directories->begin(), active_directories->end(), inode) !=
          active_directories->end()) {
        local_error = "symbolic link creates a directory traversal loop: " + child;
        ok = false;
        break;
      }

      Fd child_directory(open_resolved(rootfd, child, O_RDONLY | O_DIRECTORY | O_CLOEXEC));
      if (!child_directory) {
        local_error = openat2_error(child, errno);
        ok = false;
        break;
      }
      struct stat child_stat {};
      if (fstat(child_directory.get(), &child_stat) != 0 || !S_ISDIR(child_stat.st_mode) ||
          child_stat.st_dev != target_stat.st_dev || child_stat.st_ino != target_stat.st_ino) {
        local_error = "directory changed while scanning: " + child;
        ok = false;
        break;
      }

      active_directories->push_back(inode);
      const bool nested_ok = scan_directory(rootfd, child, child_directory.get(),
                                            active_directories, state,
                                            recursion_depth + 1, &local_error);
      active_directories->pop_back();
      if (!nested_ok) {
        ok = false;
        break;
      }
      continue;
    }

    if (S_ISREG(target_stat.st_mode)) {
      std::string path_error;
      if (!valid_relative_path(child, &path_error)) {
        local_error = "invalid output path " + child + ": " + path_error;
        ok = false;
        break;
      }
      if (state->files.size() >= kMaxEntryCount) {
        local_error = "distribution contains too many files";
        ok = false;
        break;
      }
      if (!state->file_paths.insert(child).second) {
        local_error = "duplicate output path while scanning: " + child;
        ok = false;
        break;
      }
      ScannedFile file;
      file.path = child;
      file.executable = (target_stat.st_mode & 0111) != 0;
      state->files.push_back(std::move(file));
      continue;
    }

    local_error = "unsupported non-regular file in distribution root: " + child;
    ok = false;
    break;
  }

  closedir(directory);
  if (!ok) {
    return fail(error, local_error);
  }
  if (readdir_error != 0) {
    return fail(error, errno_message("readdir", readdir_error));
  }
  return true;
}

bool scan_distribution(int rootfd, std::vector<ScannedFile>* files, std::string* error) {
  struct stat root_stat {};
  if (fstat(rootfd, &root_stat) != 0 || !S_ISDIR(root_stat.st_mode)) {
    return fail(error, "distribution root is not a directory");
  }

  ScanState state;
  std::vector<InodeId> active;
  active.push_back(InodeId{root_stat.st_dev, root_stat.st_ino});
  if (!scan_directory(rootfd, "", rootfd, &active, &state, 1, error)) {
    return false;
  }
  std::sort(state.files.begin(), state.files.end(), [](const ScannedFile& a, const ScannedFile& b) {
    return path_less_bytewise(a.path, b.path);
  });
  *files = std::move(state.files);
  return true;
}

bool copy_runtime(int runtime_fd, int output_fd, std::uint64_t* copied, std::string* error) {
  std::vector<unsigned char> buffer(256 * 1024);
  *copied = 0;
  for (;;) {
    ssize_t count;
    do {
      count = read(runtime_fd, buffer.data(), buffer.size());
    } while (count < 0 && errno == EINTR);
    if (count < 0) {
      return fail(error, errno_message("read runtime", errno));
    }
    if (count == 0) {
      return true;
    }
    if (!write_all(output_fd, buffer.data(), static_cast<std::size_t>(count), error)) {
      return false;
    }
    *copied += static_cast<std::uint64_t>(count);
  }
}

class PayloadWriter {
 public:
  PayloadWriter(int fd, std::uint64_t start) : fd_(fd), bytes_written_(start) {}

  bool write(const void* data, std::size_t size, std::string* error) {
    if (!hash_.valid()) {
      return fail(error, "failed to initialize payload SHA-256 context");
    }
    if (!write_all(fd_, data, size, error)) {
      return false;
    }
    if (!hash_.update(data, size)) {
      return fail(error, "payload SHA-256 update failed");
    }
    bytes_written_ += static_cast<std::uint64_t>(size);
    return true;
  }

  std::uint64_t bytes_written() const { return bytes_written_; }

  bool finish(Sha256Digest* digest) { return hash_.finish(digest); }

 private:
  int fd_ = -1;
  std::uint64_t bytes_written_ = 0;
  Sha256Stream hash_;
};

struct ZstdCompressionContext {
  ZstdCompressionContext() : context(ZSTD_createCCtx()) {}
  ~ZstdCompressionContext() {
    if (context != nullptr) {
      ZSTD_freeCCtx(context);
    }
  }
  ZSTD_CCtx* context = nullptr;
};

bool zstd_failed(std::size_t code) {
  return ZSTD_isError(code) != 0;
}

std::string zstd_error(const std::string& operation, std::size_t code) {
  return operation + ": " + ZSTD_getErrorName(code);
}

bool compress_file_to_buffer(int input_fd,
                             ZSTD_CCtx* cctx,
                             Sha256Stream* plain_hash,
                             std::vector<unsigned char>* input,
                             std::vector<unsigned char>* chunk_out,
                             std::vector<unsigned char>* compressed_out,
                             std::uint64_t* plain_size,
                             Sha256Digest* plain_sha256,
                             std::string* error) {
  std::size_t code = ZSTD_CCtx_reset(cctx, ZSTD_reset_session_only);
  if (zstd_failed(code)) {
    return fail(error, zstd_error("zstd reset session", code));
  }
  if (!plain_hash->reset()) {
    return fail(error, "failed to initialize file SHA-256 context");
  }
  compressed_out->clear();
  std::uint64_t input_size = 0;

  for (;;) {
    ssize_t count;
    do {
      count = read(input_fd, input->data(), input->size());
    } while (count < 0 && errno == EINTR);
    if (count < 0) {
      return fail(error, errno_message("read input file", errno));
    }
    if (count == 0) {
      break;
    }

    input_size += static_cast<std::uint64_t>(count);
    if (!plain_hash->update(input->data(), static_cast<std::size_t>(count))) {
      return fail(error, "file SHA-256 update failed");
    }

    ZSTD_inBuffer in{input->data(), static_cast<std::size_t>(count), 0};
    while (in.pos < in.size) {
      ZSTD_outBuffer out{chunk_out->data(), chunk_out->size(), 0};
      code = ZSTD_compressStream2(cctx, &out, &in, ZSTD_e_continue);
      if (zstd_failed(code)) {
        return fail(error, zstd_error("zstd compress", code));
      }
      if (out.pos != 0) {
        compressed_out->insert(compressed_out->end(), chunk_out->data(),
                               chunk_out->data() + out.pos);
      }
    }
  }

  ZSTD_inBuffer empty{input->data(), 0, 0};
  for (;;) {
    ZSTD_outBuffer out{chunk_out->data(), chunk_out->size(), 0};
    code = ZSTD_compressStream2(cctx, &out, &empty, ZSTD_e_end);
    if (zstd_failed(code)) {
      return fail(error, zstd_error("zstd finish frame", code));
    }
    if (out.pos != 0) {
      compressed_out->insert(compressed_out->end(), chunk_out->data(),
                             chunk_out->data() + out.pos);
    }
    if (code == 0) {
      break;
    }
  }

  if (!plain_hash->finish(plain_sha256)) {
    return fail(error, "file SHA-256 finalization failed");
  }
  *plain_size = input_size;
  return true;
}

struct CompressedWindowItem {
  bool executable = false;
  std::uint64_t plain_size = 0;
  Sha256Digest plain_sha256{};
  std::vector<unsigned char> compressed;
};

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

struct TempOutput {
  std::string path;
  Fd fd;
  bool active = false;

  ~TempOutput() {
    if (active) {
      unlink(path.c_str());
    }
  }
};

bool create_temp_output(const std::filesystem::path& output_path,
                        TempOutput* temp,
                        std::string* error) {
  const std::filesystem::path parent = output_path.has_parent_path()
                                           ? output_path.parent_path()
                                           : std::filesystem::path(".");
  for (int attempt = 0; attempt < 100; ++attempt) {
    const std::string leaf = ".emoon-pack." + std::to_string(getpid()) + "." +
                             random_token() + ".tmp";
    const std::filesystem::path candidate = parent / leaf;
    const int fd = open(candidate.c_str(), O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                        0600);
    if (fd >= 0) {
      temp->path = candidate.string();
      temp->fd.reset(fd);
      temp->active = true;
      return true;
    }
    if (errno != EEXIST) {
      return fail(error, errno_message("create temporary output " + candidate.string(), errno));
    }
  }
  return fail(error, "could not allocate a unique temporary output name");
}

bool fsync_directory(const std::filesystem::path& path, std::string* error) {
  Fd directory(open(path.c_str(), O_RDONLY | O_DIRECTORY | O_CLOEXEC));
  if (!directory) {
    return fail(error, errno_message("open output directory for fsync", errno));
  }
  if (fsync(directory.get()) != 0) {
    return fail(error, errno_message("fsync output directory", errno));
  }
  return true;
}

bool verify_written_container(int fd,
                              const Footer& footer,
                              std::string* error) {
  Sha256Digest actual{};
  if (!sha256_fd_range(fd, footer.payload_offset, footer.payload_length, &actual, error)) {
    return false;
  }
  if (!digest_equal(actual, footer.payload_sha256)) {
    return fail(error, "written payload SHA-256 verification failed");
  }
  if (!sha256_fd_range(fd, footer.manifest_offset, footer.manifest_length, &actual, error)) {
    return false;
  }
  if (!digest_equal(actual, footer.manifest_sha256)) {
    return fail(error, "written manifest SHA-256 verification failed");
  }
  return true;
}

}  // namespace

bool pack_distribution(const PackOptions& options, PackResult* result, std::string* error) {
  if (result != nullptr) {
    *result = PackResult{};
  }
  if (options.runtime_path.empty() || options.input_directory.empty() || options.output_path.empty()) {
    return fail(error, "runtime, distribution directory, and output paths are required");
  }
  if (options.compression_level < ZSTD_minCLevel() || options.compression_level > ZSTD_maxCLevel()) {
    return fail(error, "zstd compression level is outside the supported range");
  }

  Fd root(open(options.input_directory.c_str(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC));
  if (!root) {
    return fail(error, errno_message("open distribution root (symlinks are not accepted)", errno));
  }
  Fd runtime(open(options.runtime_path.c_str(), O_RDONLY | O_NOFOLLOW | O_CLOEXEC));
  if (!runtime) {
    return fail(error, errno_message("open runtime executable (symlinks are not accepted)", errno));
  }

  struct stat runtime_stat {};
  if (fstat(runtime.get(), &runtime_stat) != 0) {
    return fail(error, errno_message("fstat runtime", errno));
  }
  if (!S_ISREG(runtime_stat.st_mode)) {
    return fail(error, "runtime is not a regular file");
  }
  if (runtime_stat.st_size <= 0) {
    return fail(error, "runtime is empty");
  }

  struct stat existing_output {};
  if (stat(options.output_path.c_str(), &existing_output) == 0 &&
      existing_output.st_dev == runtime_stat.st_dev && existing_output.st_ino == runtime_stat.st_ino) {
    return fail(error, "output must not be the same file as the input runtime");
  }

  std::vector<ScannedFile> scanned;
  if (!scan_distribution(root.get(), &scanned, error)) {
    return false;
  }

  std::vector<ManifestEntry> entries;
  entries.reserve(scanned.size());
  for (const ScannedFile& file : scanned) {
    ManifestEntry entry;
    entry.path = file.path;
    entry.executable = file.executable;
    entries.push_back(std::move(entry));
  }

  TempOutput temp;
  const std::filesystem::path output_path(options.output_path);
  if (!create_temp_output(output_path, &temp, error)) {
    return false;
  }

  std::uint64_t payload_offset = 0;
  if (!copy_runtime(runtime.get(), temp.fd.get(), &payload_offset, error)) {
    return false;
  }
  if (payload_offset == 0) {
    return fail(error, "runtime copy is empty");
  }

  PayloadWriter payload(temp.fd.get(), 0);
  std::uint64_t total_uncompressed = 0;
  const unsigned int hw_threads = std::thread::hardware_concurrency();
  const std::size_t worker_count =
      entries.size() < 16
          ? 1
          : std::min<std::size_t>(std::max<std::size_t>(1, hw_threads > 0 ? hw_threads : 4), 8);
  constexpr std::size_t kWindowSize = 256;
  std::vector<CompressedWindowItem> window_items(std::min(kWindowSize, entries.size()));

  for (std::size_t base = 0; base < entries.size(); base += kWindowSize) {
    const std::size_t count = std::min(kWindowSize, entries.size() - base);
    std::atomic<std::size_t> next_slot{0};
    std::atomic<bool> failed{false};
    std::mutex error_mu;
    std::string first_error;

    auto worker_fn = [&]() {
      ZstdCompressionContext compression;
      if (compression.context == nullptr) {
        std::lock_guard<std::mutex> lock(error_mu);
        if (!failed.exchange(true)) {
          first_error = "failed to allocate zstd compression context";
        }
        return;
      }
      std::size_t code = ZSTD_CCtx_setParameter(compression.context, ZSTD_c_compressionLevel,
                                                options.compression_level);
      if (zstd_failed(code)) {
        std::lock_guard<std::mutex> lock(error_mu);
        if (!failed.exchange(true)) {
          first_error = zstd_error("zstd set compression level", code);
        }
        return;
      }
      code = ZSTD_CCtx_setParameter(compression.context, ZSTD_c_checksumFlag, 1);
      if (zstd_failed(code)) {
        std::lock_guard<std::mutex> lock(error_mu);
        if (!failed.exchange(true)) {
          first_error = zstd_error("zstd set checksum flag", code);
        }
        return;
      }

      Sha256Stream plain_hash;
      std::vector<unsigned char> input(128 * 1024);
      std::vector<unsigned char> chunk_out(ZSTD_CStreamOutSize());

      for (;;) {
        if (failed.load(std::memory_order_relaxed)) {
          return;
        }
        const std::size_t slot = next_slot.fetch_add(1, std::memory_order_relaxed);
        if (slot >= count) {
          return;
        }
        const ManifestEntry& entry = entries[base + slot];
        Fd input_fd(open_resolved(root.get(), entry.path, O_RDONLY | O_CLOEXEC));
        if (!input_fd) {
          std::lock_guard<std::mutex> lock(error_mu);
          if (!failed.exchange(true)) {
            first_error = openat2_error(entry.path, errno);
          }
          return;
        }
        struct stat input_stat {};
        if (fstat(input_fd.get(), &input_stat) != 0 || !S_ISREG(input_stat.st_mode)) {
          std::lock_guard<std::mutex> lock(error_mu);
          if (!failed.exchange(true)) {
            first_error = "distribution member is no longer a regular file: " + entry.path;
          }
          return;
        }
        CompressedWindowItem& item = window_items[slot];
        item.executable = (input_stat.st_mode & 0111) != 0;
        std::string compression_error;
        if (!compress_file_to_buffer(input_fd.get(), compression.context, &plain_hash,
                                     &input, &chunk_out, &item.compressed,
                                     &item.plain_size, &item.plain_sha256,
                                     &compression_error)) {
          std::lock_guard<std::mutex> lock(error_mu);
          if (!failed.exchange(true)) {
            first_error = entry.path + ": " + compression_error;
          }
          return;
        }
        if (item.compressed.empty()) {
          std::lock_guard<std::mutex> lock(error_mu);
          if (!failed.exchange(true)) {
            first_error = "zstd produced an empty frame for " + entry.path;
          }
          return;
        }
      }
    };

    const std::size_t active_workers = std::min(worker_count, count);
    if (active_workers <= 1) {
      worker_fn();
    } else {
      std::vector<std::thread> workers;
      workers.reserve(active_workers);
      for (std::size_t t = 0; t < active_workers; ++t) {
        workers.emplace_back(worker_fn);
      }
      for (std::thread& worker : workers) {
        worker.join();
      }
    }

    if (failed.load(std::memory_order_acquire)) {
      return fail(error, first_error);
    }

    for (std::size_t slot = 0; slot < count; ++slot) {
      ManifestEntry& entry = entries[base + slot];
      CompressedWindowItem& item = window_items[slot];
      entry.executable = item.executable;
      entry.size = item.plain_size;
      entry.sha256 = item.plain_sha256;
      entry.compressed_offset = payload.bytes_written();
      entry.compressed_length = item.compressed.size();
      if (!payload.write(item.compressed.data(), item.compressed.size(), error)) {
        return false;
      }
      item.compressed.clear();
      if (item.compressed.capacity() > 512 * 1024) {
        item.compressed.shrink_to_fit();
      }
      if (total_uncompressed > std::numeric_limits<std::uint64_t>::max() - entry.size) {
        return fail(error, "uncompressed distribution size overflows 64 bits");
      }
      total_uncompressed += entry.size;
    }
  }

  const std::uint64_t payload_length = payload.bytes_written();
  if (!validate_manifest_entries(entries, payload_length, error)) {
    return false;
  }
  Sha256Digest payload_sha256{};
  if (!payload.finish(&payload_sha256)) {
    return fail(error, "payload SHA-256 finalization failed");
  }

  const std::vector<std::uint8_t> manifest = encode_manifest(entries);
  const Sha256Digest manifest_sha256 = sha256_bytes(manifest.data(), manifest.size());
  if (!write_all(temp.fd.get(), manifest.data(), manifest.size(), error)) {
    return false;
  }

  Footer footer;
  footer.payload_offset = payload_offset;
  footer.payload_length = payload_length;
  footer.manifest_offset = payload_offset + payload_length;
  footer.manifest_length = manifest.size();
  footer.payload_sha256 = payload_sha256;
  footer.manifest_sha256 = manifest_sha256;
  footer.entry_count = entries.size();

  const std::uint64_t maximum = std::numeric_limits<std::uint64_t>::max();
  if (footer.manifest_offset > maximum - footer.manifest_length ||
      footer.manifest_offset + footer.manifest_length > maximum - kFooterLength) {
    return fail(error, "packed output size overflows 64 bits");
  }
  const std::uint64_t expected_size = footer.manifest_offset + footer.manifest_length + kFooterLength;
  if (!validate_footer_geometry(footer, expected_size, error)) {
    return false;
  }
  const auto footer_bytes = encode_footer(footer);
  if (!write_all(temp.fd.get(), footer_bytes.data(), footer_bytes.size(), error)) {
    return false;
  }

  if (!verify_written_container(temp.fd.get(), footer, error)) {
    return false;
  }

  mode_t output_mode = runtime_stat.st_mode & 0777;
  output_mode |= S_IRUSR | S_IXUSR;
  if (fchmod(temp.fd.get(), output_mode) != 0) {
    return fail(error, errno_message("fchmod output", errno));
  }
  if (fsync(temp.fd.get()) != 0) {
    return fail(error, errno_message("fsync packed output", errno));
  }
  temp.fd.reset();

  if (rename(temp.path.c_str(), options.output_path.c_str()) != 0) {
    return fail(error, errno_message("atomically publish output", errno));
  }
  temp.active = false;

  const std::filesystem::path parent = output_path.has_parent_path()
                                           ? output_path.parent_path()
                                           : std::filesystem::path(".");
  if (!fsync_directory(parent, error)) {
    return false;
  }

  if (result != nullptr) {
    result->file_count = entries.size();
    result->uncompressed_bytes = total_uncompressed;
    result->payload_bytes = payload_length;
    result->output_bytes = expected_size;
  }
  return true;
}

}  // namespace emoon::packed
