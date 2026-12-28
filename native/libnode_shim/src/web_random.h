#pragma once

#include <uv.h>
#include <v8.h>
#if defined(__APPLE__)
#include <CommonCrypto/CommonDigest.h>
#else
#include <openssl/evp.h>
#endif

namespace {
// The renderer owns no Node context. Expose only the standard, one-shot
// WebCrypto digest algorithms on attached non-shared BufferSources.
void web_digest(const v8::FunctionCallbackInfo<v8::Value>& args) {
  auto* iso = args.GetIsolate();
  auto fail = [&]() {
    iso->ThrowException(v8::Exception::TypeError(
        v8::String::NewFromUtf8Literal(iso, "Invalid digest arguments")));
  };
  if (!args[0]->IsString() || args[0].As<v8::String>()->Length() > 7) return fail();
  v8::String::Utf8Value algorithm(iso, args[0]);
  if (!*algorithm) return fail();
  const std::string_view name(*algorithm, static_cast<size_t>(algorithm.length()));
  v8::Local<v8::ArrayBuffer> buffer;
  size_t offset = 0, length = 0;
  if (args[1]->IsArrayBufferView()) {
    auto view = args[1].As<v8::ArrayBufferView>();
    buffer = view->Buffer();
    offset = view->ByteOffset();
    length = view->ByteLength();
  } else if (args[1]->IsArrayBuffer()) {
    buffer = args[1].As<v8::ArrayBuffer>();
    length = buffer->ByteLength();
  } else return fail();
  if (buffer->IsSharedArrayBuffer() || buffer->WasDetached()) return fail();
  auto store = buffer->GetBackingStore();
  if (offset > store->ByteLength() || length > store->ByteLength() - offset) return fail();
  const auto* bytes = length ? static_cast<const unsigned char*>(store->Data()) + offset :
                               reinterpret_cast<const unsigned char*>("");
  unsigned char out[64];
  unsigned int size = 0;
#if defined(__APPLE__)
  if (length > UINT32_MAX) return fail();
  const auto n = static_cast<CC_LONG>(length);
  if (name == "SHA-1") { CC_SHA1(bytes, n, out); size = CC_SHA1_DIGEST_LENGTH; }
  else if (name == "SHA-256") { CC_SHA256(bytes, n, out); size = CC_SHA256_DIGEST_LENGTH; }
  else if (name == "SHA-384") { CC_SHA384(bytes, n, out); size = CC_SHA384_DIGEST_LENGTH; }
  else if (name == "SHA-512") { CC_SHA512(bytes, n, out); size = CC_SHA512_DIGEST_LENGTH; }
  else return fail();
#else
  const EVP_MD* method = name == "SHA-1" ? EVP_sha1() :
                         name == "SHA-256" ? EVP_sha256() :
                         name == "SHA-384" ? EVP_sha384() :
                         name == "SHA-512" ? EVP_sha512() : nullptr;
  if (!method || EVP_Digest(bytes, length, out, &size, method, nullptr) != 1) return fail();
#endif
  auto result = v8::ArrayBuffer::New(iso, size);
  std::memcpy(result->GetBackingStore()->Data(), out, size);
  args.GetReturnValue().Set(result);
}

void get_random_values(const v8::FunctionCallbackInfo<v8::Value>& args) {
  auto* iso = args.GetIsolate();
  auto value = args[0];
  if (!(value->IsInt8Array() || value->IsUint8Array() || value->IsUint8ClampedArray() ||
        value->IsInt16Array() || value->IsUint16Array() || value->IsInt32Array() ||
        value->IsUint32Array() || value->IsBigInt64Array() || value->IsBigUint64Array())) {
    iso->ThrowException(v8::Exception::TypeError(
        v8::String::NewFromUtf8Literal(iso, "Expected an integer typed array")));
    return;
  }
  auto view = value.As<v8::TypedArray>();
  auto buffer = view->Buffer();
  if (buffer->IsSharedArrayBuffer() || buffer->WasDetached()) {
    iso->ThrowException(v8::Exception::TypeError(
        v8::String::NewFromUtf8Literal(iso, "Expected an attached non-shared buffer")));
    return;
  }
  const size_t size = view->ByteLength();
  if (size > 65536) {
    auto error = v8::Exception::Error(v8::String::NewFromUtf8Literal(iso, "Exceeded 65536 bytes"));
    if (!error.As<v8::Object>()->CreateDataProperty(iso->GetCurrentContext(),
            v8::String::NewFromUtf8Literal(iso, "name"),
            v8::String::NewFromUtf8Literal(iso, "QuotaExceededError")).FromMaybe(false)) return;
    iso->ThrowException(error);
    return;
  }
  auto storage = buffer->GetBackingStore();
  if (size && uv_random(nullptr, nullptr, static_cast<unsigned char*>(storage->Data()) +
                        view->ByteOffset(), size, 0, nullptr) != 0) {
    iso->ThrowException(v8::Exception::Error(
        v8::String::NewFromUtf8Literal(iso, "System random source unavailable")));
    return;
  }
  args.GetReturnValue().Set(value);
}

bool install_web_random(v8::Isolate* iso, v8::Local<v8::Context> ctx) {
  auto crypto = v8::Object::New(iso);
  v8::Local<v8::Function> fn, digest;
  return v8::Function::New(ctx, get_random_values).ToLocal(&fn) &&
         v8::Function::New(ctx, web_digest).ToLocal(&digest) &&
         crypto->CreateDataProperty(ctx, v8::String::NewFromUtf8Literal(iso, "__emoonDigest"), digest).FromMaybe(false) &&
         crypto->CreateDataProperty(ctx, v8::String::NewFromUtf8Literal(iso, "getRandomValues"), fn).FromMaybe(false) &&
         ctx->Global()->CreateDataProperty(ctx, v8::String::NewFromUtf8Literal(iso, "crypto"), crypto).FromMaybe(false);
}
}  // namespace
