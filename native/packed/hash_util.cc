#include "hash_util.h"

#include <openssl/evp.h>

#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <system_error>
#include <unistd.h>
#include <vector>

namespace emoon::packed {

Sha256Stream::Sha256Stream() : context_(EVP_MD_CTX_new()) {
  if (context_ != nullptr && EVP_DigestInit_ex(context_, EVP_sha256(), nullptr) != 1) {
    EVP_MD_CTX_free(context_);
    context_ = nullptr;
  }
}

Sha256Stream::~Sha256Stream() {
  EVP_MD_CTX_free(context_);
}

bool Sha256Stream::valid() const {
  return context_ != nullptr;
}

bool Sha256Stream::reset() {
  if (context_ == nullptr) {
    context_ = EVP_MD_CTX_new();
    if (context_ == nullptr) {
      return false;
    }
  }
  if (EVP_DigestInit_ex(context_, EVP_sha256(), nullptr) != 1) {
    return false;
  }
  finalized_ = false;
  return true;
}

bool Sha256Stream::update(const void* data, std::size_t size) {
  if (context_ == nullptr || finalized_) {
    return false;
  }
  if (size == 0) {
    return true;
  }
  return EVP_DigestUpdate(context_, data, size) == 1;
}

bool Sha256Stream::finish(Sha256Digest* digest) {
  if (context_ == nullptr || finalized_ || digest == nullptr) {
    return false;
  }
  unsigned int length = 0;
  if (EVP_DigestFinal_ex(context_, digest->data(), &length) != 1 || length != digest->size()) {
    return false;
  }
  finalized_ = true;
  return true;
}

Sha256Digest sha256_bytes(const void* data, std::size_t size) {
  Sha256Digest digest{};
  Sha256Stream stream;
  if (!stream.valid() || !stream.update(data, size) || !stream.finish(&digest)) {
    digest.fill(0);
  }
  return digest;
}

bool sha256_fd_range_with_scratch(int fd,
                                  std::uint64_t offset,
                                  std::uint64_t length,
                                  Sha256Stream* stream,
                                  std::vector<unsigned char>* buffer,
                                  Sha256Digest* digest,
                                  std::string* error) {
  if (digest == nullptr || stream == nullptr || buffer == nullptr) {
    if (error != nullptr) {
      *error = "SHA-256 output or scratch pointer is null";
    }
    return false;
  }
  if (!stream->reset()) {
    if (error != nullptr) {
      *error = "failed to initialize OpenSSL SHA-256 context";
    }
    return false;
  }
  if (buffer->empty()) {
    buffer->resize(64 * 1024);
  }
#if defined(POSIX_FADV_SEQUENTIAL)
  if (length >= 256 * 1024) {
    (void)posix_fadvise(fd, static_cast<off_t>(offset), static_cast<off_t>(length),
                        POSIX_FADV_SEQUENTIAL);
  }
#endif

  std::uint64_t position = offset;
  std::uint64_t remaining = length;
  while (remaining > 0) {
    const std::size_t wanted = static_cast<std::size_t>(
        remaining < buffer->size() ? remaining : buffer->size());
    ssize_t count;
    do {
      count = pread(fd, buffer->data(), wanted, static_cast<off_t>(position));
    } while (count < 0 && errno == EINTR);
    if (count < 0) {
      if (error != nullptr) {
        *error = errno_message("pread while hashing", errno);
      }
      return false;
    }
    if (count == 0) {
      if (error != nullptr) {
        *error = "unexpected end of file while hashing";
      }
      return false;
    }
    if (!stream->update(buffer->data(), static_cast<std::size_t>(count))) {
      if (error != nullptr) {
        *error = "OpenSSL SHA-256 update failed";
      }
      return false;
    }
    position += static_cast<std::uint64_t>(count);
    remaining -= static_cast<std::uint64_t>(count);
  }

  if (!stream->finish(digest)) {
    if (error != nullptr) {
      *error = "OpenSSL SHA-256 finalization failed";
    }
    return false;
  }
  return true;
}

bool sha256_fd_range(int fd,
                     std::uint64_t offset,
                     std::uint64_t length,
                     Sha256Digest* digest,
                     std::string* error) {
  Sha256Stream stream;
  std::vector<unsigned char> buffer(length >= 256 * 1024 ? 256 * 1024 : 64 * 1024);
  return sha256_fd_range_with_scratch(fd, offset, length, &stream, &buffer, digest, error);
}

std::string errno_message(const std::string& operation, int error_number) {
  return operation + ": " + std::system_category().message(error_number);
}

}  // namespace emoon::packed
