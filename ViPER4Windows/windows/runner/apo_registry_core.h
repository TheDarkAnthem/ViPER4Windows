#ifndef RUNNER_APO_REGISTRY_CORE_H_
#define RUNNER_APO_REGISTRY_CORE_H_

#include <string>

// Registry-only part of the APO endpoint registration. No Flutter dependency,
// so it can be built and tested on its own.
namespace apo_registry {

// Which FxProperties slots carry the ViPER APO on an endpoint.
//
//   kSfxMfx  modern stream + mode effect slots (upstream default)
//   kMfx     modern mode effect slot only (one instance per endpoint)
//   kLfxGfx  legacy pre-mix + post-mix slots. Some endpoints (seen on
//            Bluetooth A2DP and NVIDIA HDMI/DP, see upstream issue #20) never
//            load an APO from the modern slots and only honour these.
//   kGfx     legacy post-mix slot only (one instance per endpoint)
enum class Mode { kSfxMfx, kMfx, kLfxGfx, kGfx };

// Accepts "sfx_mfx", "mfx", "lfx_gfx", "gfx".
bool ParseMode(const std::string &name, Mode *out);

// Enable SeTakeOwnership, SeRestore, SeBackup on the current process token.
bool EnableTakeOwnershipPrivileges(std::wstring *err);

// Puts the ViPER APO on the endpoint in the given mode. The endpoint's
// original effect values are saved once, the first time it is registered, so
// switching mode or unregistering later brings them back.
bool RegisterEndpoint(const std::wstring &endpoint_id, Mode mode,
                      std::wstring *err);

// Removes the ViPER APO and restores the values saved by RegisterEndpoint.
bool UnregisterEndpoint(const std::wstring &endpoint_id, std::wstring *err);

} // namespace apo_registry

#endif // RUNNER_APO_REGISTRY_CORE_H_
