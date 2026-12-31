#include "pack_format.h"

#include <fcntl.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#include <array>
#include <cerrno>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <system_error>
#include <vector>

namespace {

namespace fs = std::filesystem;
using emoon::packed::Footer;
using emoon::packed::ManifestEntry;

int g_failures = 0;

void check(bool condition, const std::string& message) {
  if (condition) {
    std::cout << "PASS: " << message << '\n';
  } else {
    std::cerr << "FAIL: " << message << '\n';
    ++g_failures;
  }
}

bool write_all_fd(int fd, const void* data, std::size_t size) {
  const auto* bytes = static_cast<const unsigned char*>(data);
  std::size_t written = 0;
  while (written < size) {
    const ssize_t count = write(fd, bytes + written, size - written);
    if (count <= 0) {
      return false;
    }
    written += static_cast<std::size_t>(count);
  }
  return true;
}

bool write_file(const fs::path& path, const std::string& contents, mode_t mode = 0644) {
  if (path.has_parent_path()) {
    std::error_code ec;
    fs::create_directories(path.parent_path(), ec);
    if (ec) {
      return false;
    }
  }
  const int fd = open(path.c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, mode);
  if (fd < 0) {
    return false;
  }
  const bool ok = write_all_fd(fd, contents.data(), contents.size());
  const bool chmod_ok = fchmod(fd, mode) == 0;
  close(fd);
  return ok && chmod_ok;
}

std::string read_file(const fs::path& path) {
  std::ifstream input(path, std::ios::binary);
  std::ostringstream contents;
  contents << input.rdbuf();
  return contents.str();
}

bool make_symlink(const std::string& target, const fs::path& link) {
  if (link.has_parent_path()) {
    std::error_code ec;
    fs::create_directories(link.parent_path(), ec);
    if (ec) {
      return false;
    }
  }
  return symlink(target.c_str(), link.c_str()) == 0;
}

std::string trim(const std::string& input) {
  std::size_t begin = 0;
  while (begin < input.size() && (input[begin] == '\n' || input[begin] == '\r' ||
                                  input[begin] == ' ' || input[begin] == '\t')) {
    ++begin;
  }
  std::size_t end = input.size();
  while (end > begin && (input[end - 1] == '\n' || input[end - 1] == '\r' ||
                         input[end - 1] == ' ' || input[end - 1] == '\t')) {
    --end;
  }
  return input.substr(begin, end - begin);
}

struct ProcessResult {
  int exit_code = -1;
  std::string output;
};

ProcessResult run_process(const std::vector<std::string>& arguments,
                          const fs::path& cache_dir,
                          rlim_t file_size_limit = 0) {
  ProcessResult result;
  if (arguments.empty()) {
    return result;
  }

  int output_pipe[2];
  if (pipe(output_pipe) != 0) {
    return result;
  }
  const pid_t pid = fork();
  if (pid < 0) {
    close(output_pipe[0]);
    close(output_pipe[1]);
    return result;
  }
  if (pid == 0) {
    close(output_pipe[0]);
    dup2(output_pipe[1], STDOUT_FILENO);
    dup2(output_pipe[1], STDERR_FILENO);
    if (output_pipe[1] != STDOUT_FILENO && output_pipe[1] != STDERR_FILENO) {
      close(output_pipe[1]);
    }
    setenv("XDG_CACHE_HOME", cache_dir.c_str(), 1);
    setenv("HOME", cache_dir.c_str(), 1);
    if (file_size_limit != 0) {
      struct rlimit limit {};
      limit.rlim_cur = file_size_limit;
      limit.rlim_max = file_size_limit;
      setrlimit(RLIMIT_FSIZE, &limit);
    }

    std::vector<char*> argv;
    argv.reserve(arguments.size() + 1);
    for (const std::string& argument : arguments) {
      argv.push_back(const_cast<char*>(argument.c_str()));
    }
    argv.push_back(nullptr);
    execv(arguments.front().c_str(), argv.data());
    const std::string message = "execv failed: " + std::string(strerror(errno)) + "\n";
    write(STDERR_FILENO, message.data(), message.size());
    _exit(127);
  }

  close(output_pipe[1]);
  std::array<char, 4096> buffer{};
  for (;;) {
    const ssize_t count = read(output_pipe[0], buffer.data(), buffer.size());
    if (count <= 0) {
      break;
    }
    result.output.append(buffer.data(), static_cast<std::size_t>(count));
  }
  close(output_pipe[0]);

  int status = 0;
  pid_t waited;
  do {
    waited = waitpid(pid, &status, 0);
  } while (waited < 0 && errno == EINTR);
  if (waited == pid && WIFEXITED(status)) {
    result.exit_code = WEXITSTATUS(status);
  } else if (waited == pid && WIFSIGNALED(status)) {
    result.exit_code = 128 + WTERMSIG(status);
  }
  return result;
}

bool flip_byte(const fs::path& path, std::uint64_t offset) {
  const int fd = open(path.c_str(), O_RDWR | O_CLOEXEC);
  if (fd < 0) {
    return false;
  }
  unsigned char byte = 0;
  if (pread(fd, &byte, 1, static_cast<off_t>(offset)) != 1) {
    close(fd);
    return false;
  }
  byte ^= 0x01;
  const bool ok = pwrite(fd, &byte, 1, static_cast<off_t>(offset)) == 1;
  close(fd);
  return ok;
}

bool read_packed_footer(const fs::path& path, Footer* footer) {
  struct stat status {};
  if (stat(path.c_str(), &status) != 0 ||
      static_cast<std::uint64_t>(status.st_size) < emoon::packed::kFooterLength) {
    return false;
  }
  const int fd = open(path.c_str(), O_RDONLY | O_CLOEXEC);
  if (fd < 0) {
    return false;
  }
  std::array<std::uint8_t, emoon::packed::kFooterLength> bytes{};
  const off_t offset = static_cast<off_t>(status.st_size - emoon::packed::kFooterLength);
  const ssize_t count = pread(fd, bytes.data(), bytes.size(), offset);
  close(fd);
  if (count != static_cast<ssize_t>(bytes.size())) {
    return false;
  }
  std::string error;
  return emoon::packed::decode_footer(bytes, footer, &error);
}

void test_format_validation() {
  ManifestEntry first;
  first.path = "a.txt";
  first.size = 0;
  first.compressed_offset = 0;
  first.compressed_length = 9;
  ManifestEntry second;
  second.path = "dir/b.txt";
  second.size = 12;
  second.compressed_offset = 9;
  second.compressed_length = 11;
  second.executable = true;

  std::string error;
  check(emoon::packed::validate_manifest_entries({first, second}, 20, &error),
        "valid sorted manifest is accepted");

  ManifestEntry traversal = first;
  traversal.path = "../escape";
  check(!emoon::packed::validate_manifest_entries({traversal}, 9, &error),
        "manifest traversal path is rejected");

  ManifestEntry duplicate = first;
  check(!emoon::packed::validate_manifest_entries({first, duplicate}, 18, &error),
        "duplicate manifest paths are rejected");

  check(!emoon::packed::validate_manifest_entries({second, first}, 20, &error),
        "unsorted manifest entries are rejected");

  ManifestEntry overlapping = second;
  overlapping.compressed_offset = 10;
  check(!emoon::packed::validate_manifest_entries({first, overlapping}, 21, &error),
        "non-contiguous or corrupt compressed bounds are rejected");

  std::vector<ManifestEntry> entries{first, second};
  std::vector<std::uint8_t> encoded = emoon::packed::encode_manifest(entries);
  std::vector<ManifestEntry> decoded;
  check(emoon::packed::decode_manifest(encoded, 20, 2, &decoded, &error) &&
            decoded.size() == 2 && decoded[1].executable,
        "manifest encode/decode round trip");

  encoded[emoon::packed::kManifestHeaderLength + 4] = 2;
  check(!emoon::packed::decode_manifest(encoded, 20, 2, &decoded, &error),
        "non-regular/non-boolean entry type bits are rejected");

  Footer footer;
  footer.payload_offset = 100;
  footer.payload_length = 20;
  footer.manifest_offset = 120;
  footer.manifest_length = emoon::packed::encode_manifest(entries).size();
  footer.entry_count = 2;
  footer.payload_sha256.fill(1);
  footer.manifest_sha256.fill(2);
  auto encoded_footer = emoon::packed::encode_footer(footer);
  Footer decoded_footer;
  check(emoon::packed::decode_footer(encoded_footer, &decoded_footer, &error) &&
            decoded_footer.payload_offset == 100 && decoded_footer.entry_count == 2,
        "footer encode/decode round trip");
  encoded_footer[100] ^= 0x80;
  check(!emoon::packed::decode_footer(encoded_footer, &decoded_footer, &error),
        "corrupt footer checksum is rejected");
}

bool create_basic_distribution(const fs::path& root) {
  std::string binary(32768, '\0');
  for (std::size_t index = 0; index < binary.size(); ++index) {
    binary[index] = static_cast<char>((index * 37U + 11U) & 0xffU);
  }
  if (!write_file(root / "LICENSES" / "MIT.txt", "MIT license test text\n")) {
    return false;
  }
  if (!write_file(root / "assets" / "index.html", "<html>emoon</html>\n")) {
    return false;
  }
  if (!write_file(root / "assets" / "data.txt", "payload data\n")) {
    return false;
  }
  if (!write_file(root / "bin" / "app", "#!/bin/sh\nexit 0\n", 0755)) {
    return false;
  }
  if (!write_file(root / "nested" / "deep" / "file.bin", binary)) {
    return false;
  }
  if (!write_file(root / "empty.bin", "")) {
    return false;
  }
  if (!make_symlink("data.txt", root / "assets" / "data-link.txt")) {
    return false;
  }
  if (!make_symlink("../nested", root / "assets" / "dir-link")) {
    return false;
  }
  return true;
}

bool pack_distribution(const fs::path& packer,
                       const fs::path& runtime,
                       const fs::path& source,
                       const fs::path& output,
                       const fs::path& cache,
                       std::string* output_text = nullptr) {
  const ProcessResult result = run_process({packer.string(), "--runtime", runtime.string(),
                                            "--dir", source.string(), "--out", output.string(),
                                            "--level", "3"},
                                           cache);
  if (output_text != nullptr) {
    *output_text = result.output;
  }
  return result.exit_code == 0;
}

void test_packer_rejects_bad_links(const fs::path& packer,
                                   const fs::path& runtime,
                                   const fs::path& work,
                                   const fs::path& cache) {
  const fs::path base = work / "bad-links";
  std::error_code ec;
  fs::create_directories(base, ec);

  const fs::path escape_root = base / "escape-root";
  write_file(escape_root / "ok.txt", "ok\n");
  write_file(base / "outside.txt", "outside\n");
  make_symlink("../outside.txt", escape_root / "escape");
  check(!pack_distribution(packer, runtime, escape_root, base / "escape-pack", cache),
        "packer rejects a symlink escaping the distribution root");

  const fs::path dangling_root = base / "dangling-root";
  write_file(dangling_root / "ok.txt", "ok\n");
  make_symlink("missing-target", dangling_root / "dangling");
  check(!pack_distribution(packer, runtime, dangling_root, base / "dangling-pack", cache),
        "packer rejects a dangling symlink");

  const fs::path loop_root = base / "loop-root";
  write_file(loop_root / "ok.txt", "ok\n");
  make_symlink("b", loop_root / "a");
  make_symlink("a", loop_root / "b");
  check(!pack_distribution(packer, runtime, loop_root, base / "loop-pack", cache),
        "packer rejects a symbolic link loop");

  const fs::path self_loop_root = base / "self-loop-root";
  write_file(self_loop_root / "ok.txt", "ok\n");
  make_symlink(".", self_loop_root / "self");
  check(!pack_distribution(packer, runtime, self_loop_root, base / "self-loop-pack", cache),
        "packer rejects a directory traversal loop");
}

void test_concurrent_execution(const fs::path& packed,
                               const fs::path& work,
                               const fs::path& cache) {
  constexpr int kChildren = 6;
  std::error_code ec;
  fs::create_directories(work, ec);
  if (ec) {
    check(false, "create concurrent test directory");
    return;
  }
  std::vector<pid_t> children;
  std::vector<fs::path> output_paths;
  for (int index = 0; index < kChildren; ++index) {
    const fs::path output_path = work / ("concurrent-output-" + std::to_string(index));
    output_paths.push_back(output_path);
    const int output_fd = open(output_path.c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    if (output_fd < 0) {
      check(false, "create concurrent output capture");
      return;
    }
    const pid_t pid = fork();
    if (pid == 0) {
      setenv("XDG_CACHE_HOME", cache.c_str(), 1);
      setenv("HOME", cache.c_str(), 1);
      dup2(output_fd, STDOUT_FILENO);
      dup2(output_fd, STDERR_FILENO);
      close(output_fd);
      execl(packed.c_str(), packed.c_str(), static_cast<char*>(nullptr));
      _exit(127);
    }
    close(output_fd);
    if (pid > 0) {
      children.push_back(pid);
    }
  }

  bool all_zero = children.size() == kChildren;
  for (pid_t pid : children) {
    int status = 0;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {
    }
    if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) {
      all_zero = false;
    }
  }
  check(all_zero, "six concurrent first extractions all succeed");

  std::string first_root;
  bool same_roots = true;
  for (const fs::path& output_path : output_paths) {
    const std::string root = trim(read_file(output_path));
    if (root.empty()) {
      same_roots = false;
      continue;
    }
    if (first_root.empty()) {
      first_root = root;
    } else if (root != first_root) {
      same_roots = false;
    }
  }
  check(same_roots && !first_root.empty(),
        "concurrent extractions publish the same atomic cache root");
}

void integration_tests(const fs::path& binary_dir, const fs::path& work) {
  const fs::path packer = binary_dir / "emoon-pack";
  const fs::path runtime = binary_dir / "test_runtime";

  const ProcessResult absent = run_process({runtime.string()}, work / "absent-cache");
  check(absent.exit_code == 2, "unpacked runtime reports payload absent");

  const fs::path basic = work / "basic";
  const fs::path source = basic / "source";
  const fs::path packed = basic / "packed-runtime";
  const fs::path cache = basic / "cache";
  check(create_basic_distribution(source), "create distribution fixture with assets and licenses");
  std::string pack_output;
  check(pack_distribution(packer, runtime, source, packed, work / "pack-cache", &pack_output),
        "packer accepts valid distribution and in-root symlinks");

  struct stat packed_status {};
  check(stat(packed.c_str(), &packed_status) == 0 && (packed_status.st_mode & S_IXUSR) != 0,
        "packed output is executable");

  const ProcessResult first = run_process({packed.string()}, cache);
  const std::string root = trim(first.output);
  check(first.exit_code == 0 && !root.empty(), "first extraction succeeds");
  check(root.find(cache.string() + "/emoon/packed-v1/") == 0,
        "distribution root is inside the private XDG cache");

  check(read_file(root + "/LICENSES/MIT.txt") == "MIT license test text\n",
        "license file is included and extracted");
  check(read_file(root + "/assets/index.html") == "<html>emoon</html>\n",
        "asset file is included and extracted");
  check(read_file(root + "/assets/data-link.txt") == "payload data\n",
        "in-root file symlink is dereferenced");
  struct stat link_status {};
  check(lstat((root + "/assets/data-link.txt").c_str(), &link_status) == 0 &&
            S_ISREG(link_status.st_mode) && !S_ISLNK(link_status.st_mode),
        "extracted dereferenced link is a regular file, not a symlink");
  check(read_file(root + "/assets/dir-link/deep/file.bin") == read_file(source / "nested/deep/file.bin"),
        "in-root directory symlink is dereferenced recursively");
  check(read_file(root + "/empty.bin").empty(), "empty regular file is preserved");
  struct stat executable_status {};
  check(stat((root + "/bin/app").c_str(), &executable_status) == 0 &&
            (executable_status.st_mode & 0777) == 0700,
        "executable bit is preserved in private mode");
  struct stat root_status {};
  check(stat(root.c_str(), &root_status) == 0 && (root_status.st_mode & 0777) == 0700,
        "cached distribution root is private");

  const ProcessResult second = run_process({packed.string()}, cache);
  check(second.exit_code == 0 && trim(second.output) == root,
        "verified existing cache is reused atomically");

  const ProcessResult read_ok = run_process({packed.string(), "--read-entry", "assets/index.html"}, cache);
  check(read_ok.exit_code == 0 && read_ok.output == "<html>emoon</html>\n",
        "emoon_packed_read_entry reads a valid packed entry");
  const ProcessResult read_missing = run_process({packed.string(), "--read-entry", "does/not/exist"}, cache);
  check(read_missing.exit_code == 2,
        "emoon_packed_read_entry reports missing entry as absent");
  const ProcessResult read_traversal = run_process({packed.string(), "--read-entry", "../etc/passwd"}, cache);
  check(read_traversal.exit_code == 2,
        "emoon_packed_read_entry does not match traversal paths");

  Footer footer;
  check(read_packed_footer(packed, &footer) && footer.payload_length > 0,
        "packed footer and payload bounds can be decoded");

  const fs::path corrupt_footer = basic / "corrupt-footer";
  fs::copy_file(packed, corrupt_footer, fs::copy_options::overwrite_existing);
  struct stat packed_size {};
  stat(packed.c_str(), &packed_size);
  flip_byte(corrupt_footer, static_cast<std::uint64_t>(packed_size.st_size) - 1);
  chmod(corrupt_footer.c_str(), 0755);
  const ProcessResult corrupt_footer_result = run_process({corrupt_footer.string()}, basic / "corrupt-footer-cache");
  check(corrupt_footer_result.exit_code == 3, "corrupt footer is rejected as invalid");

  const fs::path corrupt_payload = basic / "corrupt-payload";
  fs::copy_file(packed, corrupt_payload, fs::copy_options::overwrite_existing);
  chmod(corrupt_payload.c_str(), 0755);
  if (footer.payload_length > 0) {
    flip_byte(corrupt_payload, footer.payload_offset);
  }
  const ProcessResult corrupt_payload_result = run_process({corrupt_payload.string()}, basic / "corrupt-payload-cache");
  check(corrupt_payload_result.exit_code == 3, "corrupt zstd payload is rejected as invalid");
  check(run_process({corrupt_payload.string()}, cache).exit_code == 3,
        "warm cache does not mask a damaged payload");
  const fs::path corrupt_magic = basic / "corrupt-magic";
  fs::copy_file(packed, corrupt_magic, fs::copy_options::overwrite_existing);
  chmod(corrupt_magic.c_str(), 0755);
  flip_byte(corrupt_magic, packed_size.st_size - emoon::packed::kFooterLength);
  check(run_process({corrupt_magic.string()}, cache).exit_code == 3,
        "damaged magic cannot fall back to plain startup");
  for (const auto missing : {std::uint64_t{1}, emoon::packed::kFooterLength}) {
    const fs::path truncated_footer =
        basic / ("truncated-footer-" + std::to_string(missing));
    fs::copy_file(packed, truncated_footer, fs::copy_options::overwrite_existing);
    chmod(truncated_footer.c_str(), 0755);
    fs::resize_file(truncated_footer, packed_size.st_size - missing);
    check(run_process({truncated_footer.string()}, cache).exit_code == 3,
          "truncated footer is invalid even on warm startup");
  }

  test_packer_rejects_bad_links(packer, runtime, work, work / "bad-link-pack-cache");
  test_concurrent_execution(packed, work / "concurrency", work / "concurrency" / "cache");

  const fs::path empty_case = work / "empty-case";
  const fs::path empty_source = empty_case / "source";
  std::error_code empty_ec;
  fs::create_directories(empty_source, empty_ec);
  const fs::path empty_packed = empty_case / "packed-runtime";
  const bool empty_packed_ok = !empty_ec &&
      pack_distribution(packer, runtime, empty_source, empty_packed, empty_case / "pack-cache");
  check(empty_packed_ok, "packer accepts an empty distribution");
  const ProcessResult empty_result = run_process({empty_packed.string()}, empty_case / "cache");
  check(empty_result.exit_code == 0 && !trim(empty_result.output).empty(),
        "empty distribution extracts successfully");

  const std::string tampered = root + "/assets/data.txt";
  unlink(tampered.c_str());
  symlink("/etc/passwd", tampered.c_str());
  const ProcessResult tampered_result = run_process({packed.string()}, cache);
  check(tampered_result.exit_code == 0 &&
            read_file(tampered) == "payload data\n" &&
            lstat(tampered.c_str(), &link_status) == 0 && S_ISREG(link_status.st_mode),
        "planted cache symlink is never followed and cache is rebuilt");

  const fs::path limited_cache = basic / "limited-cache";
  const ProcessResult limited = run_process({packed.string()}, limited_cache, 8192);
  check(limited.exit_code == 3, "disk-full style write failure does not publish a partial root");
  const ProcessResult restarted = run_process({packed.string()}, limited_cache);
  check(restarted.exit_code == 0 &&
            read_file(trim(restarted.output) + "/nested/deep/file.bin").size() == 32768,
        "restart after interrupted disk-full extraction verifies and publishes a complete root");
}

}  // namespace

int main(int argc, char** argv) {
  if (argc != 2) {
    std::cerr << "usage: test_pack_format <binary directory>\n";
    return 2;
  }

  try {
    const fs::path binary_dir = fs::absolute(argv[1]);
    const fs::path work = binary_dir / "test-work";
    std::error_code ec;
    fs::remove_all(work, ec);
    fs::create_directories(work, ec);
    if (ec) {
      std::cerr << "cannot create test work directory: " << ec.message() << '\n';
      return 2;
    }

    test_format_validation();
    integration_tests(binary_dir, work);
  } catch (const std::exception& exception) {
    std::cerr << "test harness exception: " << exception.what() << '\n';
    return 2;
  }

  if (g_failures != 0) {
    std::cerr << g_failures << " test assertion(s) failed\n";
    return 1;
  }
  std::cout << "all pack format tests passed\n";
  return 0;
}
