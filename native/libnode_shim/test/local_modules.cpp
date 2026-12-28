#include "local_modules.h"

#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>

namespace fs = std::filesystem;

namespace {
struct Fixture {
  fs::path root;
  Fixture() {
    std::string pattern = (fs::temp_directory_path() / "local-modules-XXXXXX").string();
    if (!mkdtemp(pattern.data())) throw std::runtime_error("fixture directory");
    root = pattern;
  }
  ~Fixture() {
    std::error_code ec;
    fs::remove_all(root, ec);
  }
};

void check(bool condition, int line) {
  if (!condition) throw std::runtime_error("local module test at line " + std::to_string(line));
}
#define CHECK(condition) check((condition), __LINE__)
}  // namespace

int main() try {
  using namespace emoon_local;
  CHECK(resolve("ui/deep/main.js?v=1#loc", "../parts/widget.mjs") == "ui/parts/widget.mjs");
  CHECK(resolve("index.html", "./js/./app.js") == "js/app.js");
  CHECK(resolve("ui/index.html", "../app.js") == "app.js");
  for (auto spec : {"app", "/app.js", "node:path", "https://example.invalid/file.js",
                    "../outside.js", "./app.js?v=1", "./app.js#one", "./app.json",
                    "./child/", "./child/%61.js", ".\\child\\app.js"}) {
    CHECK(!resolve("index.html", spec));
  }
  CHECK(file_url("/a b/文?#%.js") == "file:///a%20b/%E6%96%87%3F%23%25.js");

  Fixture dir;
  const fs::path root = dir.root / "app";
  fs::create_directories(root / "parts");
  const std::string body = "export default 42";
  std::ofstream(root / "parts/mod.js") << body;
  std::ofstream(root / "empty.mjs");
  std::ofstream(dir.root / "other.js") << body;
  fs::create_symlink(dir.root / "other.js", root / "link.js");
  fs::create_directory_symlink(root / "parts", root / "alias");
  const auto read = [&](const std::string& path, size_t budget) {
    return read_source(root.string(), path, budget);
  };
  CHECK(read("parts/mod.js", body.size()) == body);
  CHECK(read("empty.mjs", 0) == "");
  CHECK(!read("parts/mod.js", body.size() - 1));
  for (auto path : {"missing.js", "link.js", "alias/mod.js", "parts", "../other.js"})
    CHECK(!read(path, kMaxSources));
  fs::resize_file(root / "parts/mod.js", kMaxModule + 1);
  CHECK(!read("parts/mod.js", kMaxSources));
  std::cout << "local module resolution and reads passed\n";
  return 0;
} catch (const std::exception& error) {
  std::cerr << error.what() << '\n';
  return 1;
}
