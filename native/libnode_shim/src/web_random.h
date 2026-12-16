#pragma once

#include <uv.h>
#include <v8.h>

namespace {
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
  v8::Local<v8::Function> fn;
  return v8::Function::New(ctx, get_random_values).ToLocal(&fn) &&
         crypto->CreateDataProperty(ctx, v8::String::NewFromUtf8Literal(iso, "getRandomValues"), fn).FromMaybe(false) &&
         ctx->Global()->CreateDataProperty(ctx, v8::String::NewFromUtf8Literal(iso, "crypto"), crypto).FromMaybe(false);
}
}  // namespace
