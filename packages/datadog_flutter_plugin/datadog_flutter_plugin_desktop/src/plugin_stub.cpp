// Native shim for datadog_flutter_plugin_desktop, which otherwise uses dart:ffi to
// load the C SDK directly (ddsdkcpp.dll on Windows, libddsdkcpp.so on Linux). It
// handles C SDK callbacks that run on SDK threads and pass data that is only valid
// for the duration of the call:
//
// - Diagnostics: copies msg->text with strdup() and forwards the copy to Dart's
//   NativeCallable.listener, which is async. Dart frees the copy with
//   dd_flutter_free().
// - RUM context: caches the latest dd_rum_context_message_t so that any isolate can
//   read it synchronously with dd_flutter_rum_context_read(), which fills in a
//   dd_flutter_rum_context_values struct that Dart allocates.

#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>

#include "datadog/core.h"
#include "datadog/rum.h"
#include "datadog/uuid.h"

#if defined(_WIN32)
#define DD_PLUGIN_EXPORT extern "C" __declspec(dllexport)
// MSVC deprecates strdup in favour of _strdup.
#define dd_strdup _strdup
#else
#define DD_PLUGIN_EXPORT extern "C" __attribute__((visibility("default")))
#define dd_strdup strdup
#endif

// === Diagnostics ===

// Matches NativeCallable.listener's native signature:
//   void Function(Int32 level, Pointer<Char> text)
// Dart owns `text` (a strdup copy) and must free it.
typedef void (*DartDiagnosticListener)(int32_t level, char* text);

// Written once from Dart before the SDK starts; read-only from C SDK threads thereafter.
static DartDiagnosticListener g_dart_listener = nullptr;

// Registered as the C SDK's dd_core_config_set_diagnostic_handler. May be called
// from any thread. Copies msg->text so the Dart listener (async via .listener)
// receives a valid pointer when it eventually fires.
DD_PLUGIN_EXPORT void dd_flutter_diagnostic_handler(
    const dd_diagnostic_message_t* msg, void* /*userdata*/) {
  DartDiagnosticListener listener = g_dart_listener;
  if (!listener || !msg) return;
  char* copy = dd_strdup(msg->text ? msg->text : "");
  listener((int32_t)msg->level, copy);
}

// Called once from Dart (before dd_core_start) to register the NativeCallable.listener
// function pointer. Not thread-safe — must be called before the C SDK starts.
DD_PLUGIN_EXPORT void dd_flutter_set_diagnostic_listener(
    DartDiagnosticListener listener) {
  g_dart_listener = listener;
}

// Frees the diagnostic text passed to the Dart listener. On Windows, using free() from
// this DLL's own CRT avoids cross-DLL heap crashes.
DD_PLUGIN_EXPORT void dd_flutter_free(void* ptr) {
  free(ptr);
}

// === RUM context ===

// Latest values from the RUM context receiver. Empty strings mean "not set". The C SDK
// reports an all-zero session ID when there is no sampled session, which is stored as
// empty so trace sampling uses the trace ID instead of a constant session seed.
struct dd_flutter_rum_context {
  std::mutex mutex;
  std::string session_id;
  std::string user_id;
  std::string account_id;
};

// Copies of the cached values, filled in by dd_flutter_rum_context_read(). Each field
// is NULL if the value isn't set. Mirrored by DdFlutterRumContextValues in
// lib/src/plugin_shim.dart, so keep the two in sync.
struct dd_flutter_rum_context_values {
  char* session_id;
  char* user_id;
  char* account_id;
};

// Returns a copy of `value`, or NULL if `value` is empty.
static char* copy_or_null(const std::string& value) {
  return value.empty() ? nullptr : dd_strdup(value.c_str());
}

// Creates an empty cache. Pass it as the RUM context receiver's userdata, and destroy
// it with dd_flutter_rum_context_destroy() once dd_core_stop() has returned.
DD_PLUGIN_EXPORT dd_flutter_rum_context* dd_flutter_rum_context_create() {
  return new dd_flutter_rum_context();
}

DD_PLUGIN_EXPORT void dd_flutter_rum_context_destroy(dd_flutter_rum_context* context) {
  delete context;
}

// Registered with dd_rum_config_set_context_receiver. Runs on an SDK thread.
DD_PLUGIN_EXPORT void dd_flutter_rum_context_receiver(
    const dd_rum_context_message_t* message, void* userdata) {
  auto* context = static_cast<dd_flutter_rum_context*>(userdata);
  if (!context || !message) return;
  std::string session_id;
  if (!dd_uuid_is_zero(&message->session_id)) {
    char session_id_buffer[37];
    dd_uuid_to_string(&message->session_id, session_id_buffer);
    session_id = session_id_buffer;
  }
  std::string user_id = message->user_id ? message->user_id : "";
  std::string account_id = message->account_id ? message->account_id : "";

  std::lock_guard<std::mutex> lock(context->mutex);
  context->session_id = std::move(session_id);
  context->user_id = std::move(user_id);
  context->account_id = std::move(account_id);
}

// Fills `values` with copies of the cached values. The caller releases them with
// dd_flutter_rum_context_values_clear(). May be called from any thread.
DD_PLUGIN_EXPORT void dd_flutter_rum_context_read(
    dd_flutter_rum_context* context, dd_flutter_rum_context_values* values) {
  if (!context || !values) return;
  std::lock_guard<std::mutex> lock(context->mutex);
  values->session_id = copy_or_null(context->session_id);
  values->user_id = copy_or_null(context->user_id);
  values->account_id = copy_or_null(context->account_id);
}

// Frees the strings in `values` and sets each field to NULL.
DD_PLUGIN_EXPORT void dd_flutter_rum_context_values_clear(
    dd_flutter_rum_context_values* values) {
  if (!values) return;
  free(values->session_id);
  free(values->user_id);
  free(values->account_id);
  *values = dd_flutter_rum_context_values{};
}
