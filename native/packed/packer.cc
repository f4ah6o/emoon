#include "pack_builder.h"

#include <cstdlib>
#include <iostream>
#include <string>

namespace {

void usage(std::ostream& out) {
  out << "usage: emoon-pack --runtime <file> --dir <distribution root> --out <file> [--level <zstd level>]\n";
}

bool parse_level(const std::string& text, int* level) {
  if (text.empty()) {
    return false;
  }
  char* end = nullptr;
  const long parsed = std::strtol(text.c_str(), &end, 10);
  if (end == text.c_str() || *end != '\0' || parsed < -131072 || parsed > 22) {
    return false;
  }
  *level = static_cast<int>(parsed);
  return true;
}

}  // namespace

int main(int argc, char** argv) {
  emoon::packed::PackOptions options;
  bool have_runtime = false;
  bool have_directory = false;
  bool have_output = false;

  for (int index = 1; index < argc; ++index) {
    const std::string argument(argv[index]);
    auto consume_value = [&](const char* flag, std::string* destination, bool* present) {
      if (index + 1 >= argc) {
        std::cerr << "missing value for " << flag << '\n';
        return false;
      }
      ++index;
      *destination = argv[index];
      *present = true;
      return true;
    };

    if (argument == "--help" || argument == "-h") {
      usage(std::cout);
      return 0;
    }
    if (argument == "--runtime") {
      if (!consume_value("--runtime", &options.runtime_path, &have_runtime)) {
        return 2;
      }
      continue;
    }
    if (argument == "--dir") {
      if (!consume_value("--dir", &options.input_directory, &have_directory)) {
        return 2;
      }
      continue;
    }
    if (argument == "--out") {
      if (!consume_value("--out", &options.output_path, &have_output)) {
        return 2;
      }
      continue;
    }
    if (argument == "--level") {
      if (index + 1 >= argc || !parse_level(argv[index + 1], &options.compression_level)) {
        std::cerr << "missing or invalid value for --level\n";
        return 2;
      }
      ++index;
      continue;
    }

    std::cerr << "unknown argument: " << argument << '\n';
    usage(std::cerr);
    return 2;
  }

  if (!have_runtime || !have_directory || !have_output) {
    usage(std::cerr);
    return 2;
  }

  emoon::packed::PackResult result;
  std::string error;
  if (!emoon::packed::pack_distribution(options, &result, &error)) {
    std::cerr << "emoon-pack: " << error << '\n';
    return 1;
  }

  std::cout << "packed " << result.file_count << " files, " << result.uncompressed_bytes
            << " uncompressed bytes, payload " << result.payload_bytes
            << " bytes, output " << result.output_bytes << " bytes\n";
  return 0;
}
