#include "apo_registry.h"

#include "apo_registry_core.h"

#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>

#include <string>
#include <thread>

namespace {

std::string Narrow(const std::wstring &w) {
  if (w.empty())
    return {};
  int sz = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()),
                               nullptr, 0, nullptr, nullptr);
  std::string out(static_cast<size_t>(sz), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()),
                      out.data(), sz, nullptr, nullptr);
  return out;
}

std::wstring Widen(const std::string &s) {
  if (s.empty())
    return {};
  int sz = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                               nullptr, 0);
  std::wstring out(static_cast<size_t>(sz), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                      out.data(), sz);
  return out;
}

void HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue> &call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto &method = call.method_name();
  const auto *args = std::get_if<flutter::EncodableMap>(call.arguments());

  std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(
      std::move(result));

  auto fail = [shared](const std::string &code, const std::wstring &msg) {
    shared->Error(code, Narrow(msg));
  };

  if (method == "enablePrivileges") {
    std::thread([shared, fail]() {
      std::wstring err;
      bool ok = apo_registry::EnableTakeOwnershipPrivileges(&err);
      if (ok)
        shared->Success(flutter::EncodableValue(true));
      else
        fail("PrivilegeError", err);
    }).detach();
    return;
  }

  if (method == "registerEndpoint" || method == "unregisterEndpoint") {
    if (!args) {
      shared->Error("ArgError", "expected map arguments");
      return;
    }
    auto it = args->find(flutter::EncodableValue("endpoint_id"));
    if (it == args->end() || !std::holds_alternative<std::string>(it->second)) {
      shared->Error("ArgError", "missing endpoint_id");
      return;
    }
    std::string endpoint_id_narrow = std::get<std::string>(it->second);
    std::wstring endpoint_id = Widen(endpoint_id_narrow);
    bool is_register = (method == "registerEndpoint");
    // Optional "mode": which FxProperties slots to use. Defaults to the
    // modern SFX+MFX pair.
    apo_registry::Mode mode = apo_registry::Mode::kSfxMfx;
    auto mode_it = args->find(flutter::EncodableValue("mode"));
    if (mode_it != args->end() &&
        std::holds_alternative<std::string>(mode_it->second)) {
      if (!apo_registry::ParseMode(std::get<std::string>(mode_it->second),
                                   &mode)) {
        shared->Error("ArgError", "unknown mode");
        return;
      }
    }
    std::thread([shared, endpoint_id, is_register, mode]() {
      std::wstring priv_err;
      if (!apo_registry::EnableTakeOwnershipPrivileges(&priv_err)) {
        shared->Error("PrivilegeError", Narrow(priv_err));
        return;
      }
      std::wstring err;
      bool ok = is_register
                    ? apo_registry::RegisterEndpoint(endpoint_id, mode, &err)
                    : apo_registry::UnregisterEndpoint(endpoint_id, &err);
      if (ok)
        shared->Success(flutter::EncodableValue(true));
      else
        shared->Error("RegError", Narrow(err));
    }).detach();
    return;
  }

  shared->NotImplemented();
}

} // namespace

void RegisterApoRegistryChannel(flutter::BinaryMessenger *messenger) {
  static std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      channel;
  channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "v4w/apo_registry",
      &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue> &call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) { HandleMethodCall(call, std::move(result)); });
}
