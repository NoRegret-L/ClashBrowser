#include <string>
#include <vector>

#include "napi/native_api.h"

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

bool ReadString(napi_env env, napi_value value, std::string &out) {
  size_t length = 0;
  if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok ||
      length == 0 || length > 9 * 1024 * 1024) return false;
  std::vector<char> buffer(length + 1);
  if (napi_get_value_string_utf8(env, value, buffer.data(), buffer.size(), &length) != napi_ok) return false;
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
  auto *work = static_cast<LoopbackWork *>(data);
  if (status != napi_ok && work->error.empty()) work->error = "Mihomo native command was cancelled";
  if (work->error.empty()) {
    napi_value result;
    napi_create_string_utf8(env, work->response.c_str(), work->response.size(), &result);
    napi_resolve_deferred(env, work->deferred, result);
  } else {
    napi_value message, error;
    napi_create_string_utf8(env, work->error.c_str(), work->error.size(), &message);
    napi_create_error(env, nullptr, message, &error);
    napi_reject_deferred(env, work->deferred, error);
  }
  napi_delete_async_work(env, work->work);
  delete work;
}

napi_value Command(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value args[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  auto *work = new LoopbackWork();
  if (argc != 1 || !ReadString(env, args[0], work->request)) {
    delete work;
    napi_throw_type_error(env, nullptr, "command(requestJson) expects a non-empty JSON string");
    return nullptr;
  }
  napi_value promise, resource_name;
  napi_create_promise(env, &work->deferred, &promise);
  napi_create_string_utf8(env, "AiraMihomoLoopback", NAPI_AUTO_LENGTH, &resource_name);
  if (napi_create_async_work(env, nullptr, resource_name, Execute, Complete, work, &work->work) != napi_ok) {
    delete work;
    napi_throw_error(env, nullptr, "Unable to create Mihomo async work");
    return nullptr;
  }
  if (napi_queue_async_work(env, work->work) != napi_ok) {
    napi_delete_async_work(env, work->work);
    delete work;
    napi_throw_error(env, nullptr, "Unable to queue Mihomo async work");
    return nullptr;
  }
  return promise;
}

napi_value Init(napi_env env, napi_value exports) {
  napi_property_descriptor properties[] = {
    {"command", nullptr, Command, nullptr, nullptr, nullptr, napi_default, nullptr}
  };
  napi_define_properties(env, exports, sizeof(properties) / sizeof(properties[0]), properties);
  return exports;
}

napi_module module = {
  .nm_version = 1,
  .nm_flags = 0,
  .nm_filename = nullptr,
  .nm_register_func = Init,
  .nm_modname = "aira_mihomo",
  .nm_priv = nullptr,
  .reserved = {0}
};
} // namespace

extern "C" __attribute__((constructor)) void RegisterAiraMihomoModule(void) {
  napi_module_register(&module);
}
