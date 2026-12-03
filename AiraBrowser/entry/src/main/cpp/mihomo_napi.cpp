#include <node_api.h>

#include <memory>
#include <string>
#include <vector>

extern "C" char *ClashBrowserLoopback(char *request_json);
extern "C" void ClashBrowserFree(char *value);

namespace {

struct LoopbackWork {
  napi_async_work work = nullptr;
  napi_deferred deferred = nullptr;
  std::string request;
  std::string response;
  std::string error;
};

napi_value Undefined(napi_env env) {
  napi_value value = nullptr;
  napi_get_undefined(env, &value);
  return value;
}

bool ReadString(napi_env env, napi_value value, std::string &out) {
  size_t length = 0;
  if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok ||
      length == 0 || length > 9 * 1024 * 1024) {
    return false;
  }
  std::vector<char> buffer(length + 1);
  if (napi_get_value_string_utf8(env, value, buffer.data(), buffer.size(), &length) != napi_ok) {
    return false;
  }
  out.assign(buffer.data(), length);
  return true;
}

void Execute(napi_env, void *data) {
  auto *work = static_cast<LoopbackWork *>(data);
  char *response = ClashBrowserLoopback(work->request.data());
  if (response == nullptr) {
    work->error = "Mihomo native command returned no response";
    return;
  }
  work->response.assign(response);
  ClashBrowserFree(response);
}

void Complete(napi_env env, napi_status status, void *data) {
  std::unique_ptr<LoopbackWork> work(static_cast<LoopbackWork *>(data));
  if (work->work != nullptr) {
    napi_delete_async_work(env, work->work);
    work->work = nullptr;
  }
  if (status != napi_ok && work->error.empty()) {
    work->error = "Mihomo native command was cancelled";
  }
  if (work->error.empty()) {
    napi_value result = nullptr;
    if (napi_create_string_utf8(env, work->response.c_str(), work->response.size(), &result) == napi_ok) {
      napi_resolve_deferred(env, work->deferred, result);
      return;
    }
    work->error = "Unable to create Mihomo native response";
  }
  napi_value message = nullptr;
  napi_value error = nullptr;
  if (napi_create_string_utf8(env, work->error.c_str(), work->error.size(), &message) == napi_ok &&
      napi_create_error(env, nullptr, message, &error) == napi_ok) {
    napi_reject_deferred(env, work->deferred, error);
  }
}

napi_value Command(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value args[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

  auto work = std::make_unique<LoopbackWork>();
  if (argc != 1 || !ReadString(env, args[0], work->request)) {
    napi_throw_type_error(env, nullptr, "command(requestJson) expects a non-empty JSON string");
    return Undefined(env);
  }

  napi_value promise = nullptr;
  napi_value resource_name = nullptr;
  if (napi_create_promise(env, &work->deferred, &promise) != napi_ok ||
      napi_create_string_utf8(env, "AiraMihomoLoopback", NAPI_AUTO_LENGTH, &resource_name) != napi_ok) {
    napi_throw_error(env, nullptr, "Unable to create Mihomo native promise");
    return Undefined(env);
  }
  if (napi_create_async_work(env, nullptr, resource_name, Execute, Complete, work.get(), &work->work) != napi_ok) {
    napi_throw_error(env, nullptr, "Unable to create Mihomo async work");
    return Undefined(env);
  }
  if (napi_queue_async_work(env, work->work) != napi_ok) {
    napi_delete_async_work(env, work->work);
    work->work = nullptr;
    napi_throw_error(env, nullptr, "Unable to queue Mihomo async work");
    return Undefined(env);
  }
  work.release();
  return promise;
}

void Cleanup(void *) {
  char request[] = "{\"action\":\"stop\"}";
  char *response = ClashBrowserLoopback(request);
  if (response != nullptr) {
    ClashBrowserFree(response);
  }
}

template <napi_value (*Callback)(napi_env, napi_callback_info)>
napi_value GuardedCallback(napi_env env, napi_callback_info info) noexcept {
  try {
    return Callback(env, info);
  } catch (...) {
    napi_throw_error(env, nullptr, "Unexpected Mihomo native bridge failure");
    return Undefined(env);
  }
}

napi_value RegisterModule(napi_env env, napi_value exports) {
  const napi_property_descriptor properties[] = {
    {"command", nullptr, GuardedCallback<Command>, nullptr, nullptr, nullptr, napi_default, nullptr}
  };
  if (napi_define_properties(env, exports, sizeof(properties) / sizeof(properties[0]), properties) != napi_ok ||
      napi_add_env_cleanup_hook(env, Cleanup, nullptr) != napi_ok) {
    napi_throw_error(env, nullptr, "Failed to register Mihomo native module");
  }
  return exports;
}

static napi_module g_aira_mihomo_module = {
  1,
  0,
  nullptr,
  RegisterModule,
  "aira_mihomo",
  nullptr,
  {nullptr, nullptr, nullptr, nullptr},
};

}  // namespace

extern "C" __attribute__((constructor)) void RegisterAiraMihomoModule() {
  napi_module_register(&g_aira_mihomo_module);
}
