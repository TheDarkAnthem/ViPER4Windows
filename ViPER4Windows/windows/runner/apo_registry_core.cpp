#include "apo_registry_core.h"

#include <windows.h>

#include <aclapi.h>
#include <sddl.h>

#include <cstring>
#include <sstream>
#include <vector>

namespace apo_registry {

namespace {

constexpr wchar_t kRenderRoot[] =
    L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\MMDevices\\Audio\\Render";

// Original FxProperties values are kept here, one subkey per endpoint.
constexpr wchar_t kBackupRoot[] = L"SOFTWARE\\ViPER4Windows\\Backup";

constexpr wchar_t kViperClsid[] = L"{B5A2C3D4-E6F7-4A8B-9C0D-1E2F3A4B5C6D}";

// AUDIO_SIGNALPROCESSINGMODE_DEFAULT. An SFX/MFX is only loaded for the modes
// listed in its ProcessingModes value, so an endpoint that has no such value
// needs this one or the modern slots are never used.
constexpr wchar_t kDefaultMode[] = L"{C18E2F7E-933D-4965-B7D1-1EEF228D2AF3}";

// KSNODETYPE_ANY, the value PKEY_FX_Association normally holds.
constexpr wchar_t kNodeTypeAny[] = L"{00000000-0000-0000-0000-000000000000}";

// PKEY_FX (d04e05a6) slots:
//   ,0  PKEY_FX_Association            REG_SZ
//   ,1  PKEY_FX_PreMixEffectClsid      REG_SZ  (LFX, legacy)
//   ,2  PKEY_FX_PostMixEffectClsid     REG_SZ  (GFX, legacy)
//   ,5  PKEY_FX_StreamEffectClsid      REG_SZ  (SFX)
//   ,6  PKEY_FX_ModeEffectClsid        REG_SZ  (MFX)
//   ,7  PKEY_FX_EndpointEffectClsid    REG_SZ  (EFX)
//   ,13 PKEY_CompositeFX_StreamEffectClsid     REG_MULTI_SZ
//   ,14 PKEY_CompositeFX_ModeEffectClsid       REG_MULTI_SZ
//   ,15 PKEY_CompositeFX_EndpointEffectClsid   REG_MULTI_SZ
// PKEY_*_ProcessingModes_Supported_For_Streaming (d3993a3f) hold mode GUIDs.
constexpr wchar_t kAssociation[] = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},0";
constexpr wchar_t kClsidLfx[] = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},1";
constexpr wchar_t kClsidGfx[] = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},2";
constexpr wchar_t kClsidSfx[] = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},5";
constexpr wchar_t kClsidMfx[] = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},6";
constexpr wchar_t kClsidEfx[] = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},7";
constexpr wchar_t kClsidCompositeSfx[] =
    L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},13";
constexpr wchar_t kClsidCompositeMfx[] =
    L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},14";
constexpr wchar_t kClsidCompositeEfx[] =
    L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},15";
constexpr wchar_t kModesSfx[] = L"{d3993a3f-99c2-4402-b5ec-a92a0367664b},5";
constexpr wchar_t kModesMfx[] = L"{d3993a3f-99c2-4402-b5ec-a92a0367664b},6";
// PKEY_AudioEndpoint_Disable_SysFx: non-zero switches every effect off.
constexpr wchar_t kDisableSysFx[] = L"{1da5d803-d492-4edd-8c23-e0c0ffee7f0e},5";

// Every value this file may change. Saved before the first change and put
// back on unregister.
const wchar_t *const kManagedValues[] = {
    kAssociation,       kClsidLfx,          kClsidGfx,          kClsidSfx,
    kClsidMfx,          kClsidEfx,          kClsidCompositeSfx, kClsidCompositeMfx,
    kClsidCompositeEfx, kModesSfx,          kModesMfx,          kDisableSysFx,
};

// Slots that can hold the ViPER CLSID. Used to clean up an endpoint that an
// older build registered without saving the original values.
const wchar_t *const kViperSlots[] = {
    kClsidLfx, kClsidGfx,          kClsidSfx,
    kClsidMfx, kClsidCompositeSfx, kClsidCompositeMfx,
};

std::wstring FormatHr(LSTATUS rc) {
  wchar_t buf[256];
  DWORD n = FormatMessageW(FORMAT_MESSAGE_FROM_SYSTEM, nullptr,
                           static_cast<DWORD>(rc), 0, buf,
                           sizeof(buf) / sizeof(buf[0]), nullptr);
  std::wstring text;
  if (n > 0) {
    text.assign(buf, n);
    while (!text.empty() && (text.back() == L'\r' || text.back() == L'\n')) {
      text.pop_back();
    }
  }
  std::wostringstream os;
  os << L"0x" << std::hex << static_cast<unsigned long>(rc);
  if (!text.empty())
    os << L" (" << text << L")";
  return os.str();
}

bool IsViper(const std::wstring &s) {
  return _wcsicmp(s.c_str(), kViperClsid) == 0;
}

struct RegValue {
  bool present = false;
  DWORD type = REG_NONE;
  std::vector<BYTE> data;
};

RegValue ReadValue(HKEY key, const wchar_t *name) {
  RegValue v;
  DWORD type = 0;
  DWORD size = 0;
  if (RegQueryValueExW(key, name, nullptr, &type, nullptr, &size) !=
      ERROR_SUCCESS) {
    return v;
  }
  std::vector<BYTE> data(size);
  if (RegQueryValueExW(key, name, nullptr, &type,
                       size ? data.data() : nullptr, &size) != ERROR_SUCCESS) {
    return v;
  }
  data.resize(size);
  v.present = true;
  v.type = type;
  v.data = std::move(data);
  return v;
}

LSTATUS WriteValue(HKEY key, const wchar_t *name, const RegValue &v) {
  return RegSetValueExW(key, name, 0, v.type,
                        v.data.empty() ? nullptr : v.data.data(),
                        static_cast<DWORD>(v.data.size()));
}

// Splits REG_SZ (one string) or REG_MULTI_SZ (several) into strings.
std::vector<std::wstring> ToStrings(const RegValue &v) {
  std::vector<std::wstring> out;
  if (!v.present || (v.type != REG_SZ && v.type != REG_MULTI_SZ)) {
    return out;
  }
  size_t count = v.data.size() / sizeof(wchar_t);
  std::vector<wchar_t> chars(count + 1, L'\0');
  if (count > 0) {
    memcpy(chars.data(), v.data.data(), count * sizeof(wchar_t));
  }
  size_t pos = 0;
  while (pos < count) {
    std::wstring s(chars.data() + pos);
    pos += s.size() + 1;
    if (s.empty()) {
      if (v.type == REG_SZ)
        break;
      continue;
    }
    out.push_back(s);
    if (v.type == REG_SZ)
      break;
  }
  return out;
}

RegValue MakeSz(const std::wstring &s) {
  RegValue v;
  v.present = true;
  v.type = REG_SZ;
  v.data.resize((s.size() + 1) * sizeof(wchar_t));
  memcpy(v.data.data(), s.c_str(), v.data.size());
  return v;
}

RegValue MakeMultiSz(const std::vector<std::wstring> &items) {
  std::vector<wchar_t> chars;
  for (const auto &s : items) {
    chars.insert(chars.end(), s.begin(), s.end());
    chars.push_back(L'\0');
  }
  chars.push_back(L'\0');
  RegValue v;
  v.present = true;
  v.type = REG_MULTI_SZ;
  v.data.resize(chars.size() * sizeof(wchar_t));
  memcpy(v.data.data(), chars.data(), v.data.size());
  return v;
}

// The value as it would be without ViPER in it. A value that held nothing but
// the ViPER CLSID comes back as "not present".
RegValue StripViper(const RegValue &v) {
  if (!v.present || (v.type != REG_SZ && v.type != REG_MULTI_SZ)) {
    return v;
  }
  std::vector<std::wstring> kept;
  bool had_viper = false;
  for (const auto &s : ToStrings(v)) {
    if (IsViper(s)) {
      had_viper = true;
    } else {
      kept.push_back(s);
    }
  }
  if (!had_viper) {
    return v;
  }
  if (kept.empty()) {
    return RegValue{};
  }
  return v.type == REG_SZ ? MakeSz(kept.front()) : MakeMultiSz(kept);
}

// Take ownership and grant Admin+SYSTEM FullControl on the FxProperties key.
LSTATUS RewriteFxPropertiesAcl(const std::wstring &fx_path,
                               std::wstring *diag) {
  HKEY key = nullptr;
  LSTATUS rc = RegOpenKeyExW(HKEY_LOCAL_MACHINE, fx_path.c_str(), 0,
                             WRITE_OWNER | KEY_WOW64_64KEY, &key);
  if (rc != ERROR_SUCCESS) {
    if (diag)
      *diag = L"open WRITE_OWNER: " + FormatHr(rc);
    return rc;
  }
  PSID admin_sid = nullptr;
  ConvertStringSidToSidW(L"S-1-5-32-544", &admin_sid);
  rc = SetSecurityInfo(key, SE_REGISTRY_KEY, OWNER_SECURITY_INFORMATION,
                       admin_sid, nullptr, nullptr, nullptr);
  RegCloseKey(key);
  if (rc != ERROR_SUCCESS) {
    if (diag)
      *diag = L"SetSecurityInfo OWNER: " + FormatHr(rc);
    LocalFree(admin_sid);
    return rc;
  }

  rc = RegOpenKeyExW(HKEY_LOCAL_MACHINE, fx_path.c_str(), 0,
                     WRITE_DAC | KEY_WOW64_64KEY, &key);
  if (rc != ERROR_SUCCESS) {
    if (diag)
      *diag = L"open WRITE_DAC: " + FormatHr(rc);
    LocalFree(admin_sid);
    return rc;
  }
  PSID system_sid = nullptr;
  ConvertStringSidToSidW(L"S-1-5-18", &system_sid);
  EXPLICIT_ACCESS_W ea[2] = {};
  ea[0].grfAccessPermissions = KEY_ALL_ACCESS;
  ea[0].grfAccessMode = SET_ACCESS;
  ea[0].grfInheritance = SUB_CONTAINERS_AND_OBJECTS_INHERIT;
  ea[0].Trustee.TrusteeForm = TRUSTEE_IS_SID;
  ea[0].Trustee.TrusteeType = TRUSTEE_IS_GROUP;
  ea[0].Trustee.ptstrName = static_cast<LPWCH>(admin_sid);
  ea[1] = ea[0];
  ea[1].Trustee.ptstrName = static_cast<LPWCH>(system_sid);
  ea[1].Trustee.TrusteeType = TRUSTEE_IS_USER;
  PACL acl = nullptr;
  rc = SetEntriesInAclW(2, ea, nullptr, &acl);
  if (rc != ERROR_SUCCESS) {
    if (diag)
      *diag = L"SetEntriesInAcl: " + FormatHr(rc);
  } else {
    rc = SetSecurityInfo(key, SE_REGISTRY_KEY,
                         DACL_SECURITY_INFORMATION |
                             PROTECTED_DACL_SECURITY_INFORMATION,
                         nullptr, nullptr, acl, nullptr);
    if (rc != ERROR_SUCCESS && diag) {
      *diag = L"SetSecurityInfo DACL: " + FormatHr(rc);
    }
  }
  if (acl)
    LocalFree(acl);
  RegCloseKey(key);
  LocalFree(admin_sid);
  LocalFree(system_sid);
  return rc;
}

std::wstring FxPath(const std::wstring &endpoint_id) {
  return std::wstring(kRenderRoot) + L"\\" + endpoint_id + L"\\FxProperties";
}

std::wstring BackupPath(const std::wstring &endpoint_id) {
  return std::wstring(kBackupRoot) + L"\\" + endpoint_id;
}

// Read and write access are both needed: the code below checks what is there
// before it changes anything. A handle opened with KEY_SET_VALUE alone fails
// every query with ERROR_ACCESS_DENIED, which used to make the "write the
// default mode if it is missing" step a silent no-op.
constexpr REGSAM kFxAccess = KEY_QUERY_VALUE | KEY_SET_VALUE;

// Opens FxProperties for read+write, taking ownership when the key belongs to
// TrustedInstaller. With `create`, a missing key is created.
LSTATUS OpenFxKey(const std::wstring &fx_path, bool create, HKEY *out_key,
                  std::wstring *err) {
  auto open = [&]() -> LSTATUS {
    LSTATUS rc = RegOpenKeyExW(HKEY_LOCAL_MACHINE, fx_path.c_str(), 0,
                               kFxAccess | KEY_WOW64_64KEY, out_key);
    if (rc == ERROR_FILE_NOT_FOUND && create) {
      DWORD dispo = 0;
      rc = RegCreateKeyExW(HKEY_LOCAL_MACHINE, fx_path.c_str(), 0, nullptr,
                           REG_OPTION_NON_VOLATILE,
                           kFxAccess | KEY_WOW64_64KEY, nullptr, out_key,
                           &dispo);
    }
    return rc;
  };

  LSTATUS rc = open();
  if (rc == ERROR_ACCESS_DENIED) {
    std::wstring acl_diag;
    LSTATUS acl_rc = RewriteFxPropertiesAcl(fx_path, &acl_diag);
    if (acl_rc != ERROR_SUCCESS) {
      if (err)
        *err = L"ACL rewrite failed: " + acl_diag;
      return acl_rc;
    }
    rc = open();
  }
  if (rc != ERROR_SUCCESS && rc != ERROR_FILE_NOT_FOUND && err) {
    *err = L"open FxProperties: " + FormatHr(rc);
  }
  return rc;
}

// Saves the endpoint's original values the first time it is registered. An
// existing backup is left alone, so re-registering or switching mode never
// overwrites the real originals with ViPER's own values.
LSTATUS EnsureBackup(HKEY fx_key, const std::wstring &endpoint_id) {
  HKEY backup = nullptr;
  DWORD dispo = 0;
  LSTATUS rc = RegCreateKeyExW(
      HKEY_LOCAL_MACHINE, BackupPath(endpoint_id).c_str(), 0, nullptr,
      REG_OPTION_NON_VOLATILE, KEY_QUERY_VALUE | KEY_SET_VALUE | KEY_WOW64_64KEY,
      nullptr, &backup, &dispo);
  if (rc != ERROR_SUCCESS) {
    return rc;
  }
  if (dispo == REG_CREATED_NEW_KEY) {
    for (const wchar_t *name : kManagedValues) {
      // An endpoint registered by an older build already has ViPER in its
      // slots. Those are not originals, so they are not saved.
      RegValue v = StripViper(ReadValue(fx_key, name));
      if (!v.present) {
        continue;
      }
      LSTATUS wrc = WriteValue(backup, name, v);
      if (wrc != ERROR_SUCCESS) {
        rc = wrc;
      }
    }
  }
  RegCloseKey(backup);
  if (rc != ERROR_SUCCESS && dispo == REG_CREATED_NEW_KEY) {
    // A partial backup would be mistaken for a full one later.
    RegDeleteKeyExW(HKEY_LOCAL_MACHINE, BackupPath(endpoint_id).c_str(),
                    KEY_WOW64_64KEY, 0);
  }
  return rc;
}

// Puts every managed value back to what the backup holds. A value the backup
// does not have did not exist originally and is removed. Returns false when
// the endpoint has no backup.
bool RestoreFromBackup(HKEY fx_key, const std::wstring &endpoint_id) {
  HKEY backup = nullptr;
  if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, BackupPath(endpoint_id).c_str(), 0,
                    KEY_QUERY_VALUE | KEY_WOW64_64KEY,
                    &backup) != ERROR_SUCCESS) {
    return false;
  }
  for (const wchar_t *name : kManagedValues) {
    RegValue v = ReadValue(backup, name);
    if (v.present) {
      WriteValue(fx_key, name, v);
    } else {
      RegDeleteValueW(fx_key, name);
    }
  }
  RegCloseKey(backup);
  return true;
}

void DeleteBackup(const std::wstring &endpoint_id) {
  RegDeleteKeyExW(HKEY_LOCAL_MACHINE, BackupPath(endpoint_id).c_str(),
                  KEY_WOW64_64KEY, 0);
}

bool Exists(HKEY key, const wchar_t *name) {
  return RegQueryValueExW(key, name, nullptr, nullptr, nullptr, nullptr) ==
         ERROR_SUCCESS;
}

} // namespace

bool ParseMode(const std::string &name, Mode *out) {
  Mode mode;
  if (name == "sfx_mfx") {
    mode = Mode::kSfxMfx;
  } else if (name == "mfx") {
    mode = Mode::kMfx;
  } else if (name == "lfx_gfx") {
    mode = Mode::kLfxGfx;
  } else if (name == "gfx") {
    mode = Mode::kGfx;
  } else {
    return false;
  }
  if (out)
    *out = mode;
  return true;
}

bool EnableTakeOwnershipPrivileges(std::wstring *err) {
  HANDLE token = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(),
                        TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &token)) {
    if (err)
      *err = L"OpenProcessToken: " + FormatHr(GetLastError());
    return false;
  }
  struct {
    DWORD count;
    LUID_AND_ATTRIBUTES privs[3];
  } tp{};
  tp.count = 3;
  const wchar_t *names[3] = {SE_TAKE_OWNERSHIP_NAME, SE_RESTORE_NAME,
                             SE_BACKUP_NAME};
  for (int i = 0; i < 3; ++i) {
    if (!LookupPrivilegeValueW(nullptr, names[i], &tp.privs[i].Luid)) {
      if (err)
        *err = L"LookupPrivilegeValue: " + FormatHr(GetLastError());
      CloseHandle(token);
      return false;
    }
    tp.privs[i].Attributes = SE_PRIVILEGE_ENABLED;
  }
  AdjustTokenPrivileges(token, FALSE, reinterpret_cast<PTOKEN_PRIVILEGES>(&tp),
                        sizeof(tp), nullptr, nullptr);
  DWORD rc = GetLastError();
  CloseHandle(token);
  if (rc == ERROR_NOT_ALL_ASSIGNED) {
    if (err)
      *err = L"AdjustTokenPrivileges: ERROR_NOT_ALL_ASSIGNED (some "
             L"privileges are missing from the process token)";
    return false;
  }
  if (rc != ERROR_SUCCESS) {
    if (err)
      *err = L"AdjustTokenPrivileges: " + FormatHr(rc);
    return false;
  }
  return true;
}

bool RegisterEndpoint(const std::wstring &endpoint_id, Mode mode,
                      std::wstring *err) {
  HKEY key = nullptr;
  LSTATUS rc = OpenFxKey(FxPath(endpoint_id), /*create=*/true, &key, err);
  if (rc != ERROR_SUCCESS) {
    if (err && err->empty())
      *err = L"open FxProperties: " + FormatHr(rc);
    return false;
  }

  rc = EnsureBackup(key, endpoint_id);
  if (rc != ERROR_SUCCESS) {
    if (err)
      *err = L"save original values: " + FormatHr(rc);
    RegCloseKey(key);
    return false;
  }

  // Start from the endpoint's original state so that switching from one mode
  // to another leaves nothing of the previous mode behind.
  RestoreFromBackup(key, endpoint_id);

  const RegValue viper_sz = MakeSz(kViperClsid);
  const RegValue viper_multi = MakeMultiSz({kViperClsid});
  LSTATUS first_error = ERROR_SUCCESS;
  auto write = [&](const wchar_t *name, const RegValue &v) {
    LSTATUS wrc = WriteValue(key, name, v);
    if (wrc != ERROR_SUCCESS && first_error == ERROR_SUCCESS) {
      first_error = wrc;
    }
  };

  if (!Exists(key, kAssociation)) {
    write(kAssociation, MakeSz(kNodeTypeAny));
  }

  const bool legacy = (mode == Mode::kLfxGfx || mode == Mode::kGfx);
  if (legacy) {
    // The audio engine only falls back to the legacy pre/post-mix slots when
    // no stream/mode/endpoint effect is declared, so those have to go.
    for (const wchar_t *name :
         {kClsidSfx, kClsidMfx, kClsidEfx, kClsidCompositeSfx,
          kClsidCompositeMfx, kClsidCompositeEfx}) {
      RegDeleteValueW(key, name);
    }
    if (mode == Mode::kLfxGfx) {
      write(kClsidLfx, viper_sz);
    }
    write(kClsidGfx, viper_sz);
  } else {
    if (mode == Mode::kSfxMfx) {
      write(kClsidSfx, viper_sz);
      write(kClsidCompositeSfx, viper_multi);
      if (!Exists(key, kModesSfx)) {
        write(kModesSfx, MakeMultiSz({kDefaultMode}));
      }
    }
    write(kClsidMfx, viper_sz);
    write(kClsidCompositeMfx, viper_multi);
    if (!Exists(key, kModesMfx)) {
      write(kModesMfx, MakeMultiSz({kDefaultMode}));
    }
  }

  // "Audio enhancements: Off" would bypass the APO entirely.
  RegDeleteValueW(key, kDisableSysFx);

  RegCloseKey(key);
  if (first_error != ERROR_SUCCESS) {
    if (err)
      *err = L"write FxProperties: " + FormatHr(first_error);
    return false;
  }
  return true;
}

bool UnregisterEndpoint(const std::wstring &endpoint_id, std::wstring *err) {
  HKEY key = nullptr;
  LSTATUS rc = OpenFxKey(FxPath(endpoint_id), /*create=*/false, &key, err);
  if (rc == ERROR_FILE_NOT_FOUND) {
    DeleteBackup(endpoint_id);
    return true;
  }
  if (rc != ERROR_SUCCESS) {
    if (err && err->empty())
      *err = L"open FxProperties: " + FormatHr(rc);
    return false;
  }

  if (RestoreFromBackup(key, endpoint_id)) {
    DeleteBackup(endpoint_id);
  } else {
    // Registered by a build that kept no backup: take ViPER out of each slot
    // and keep whatever else is there.
    for (const wchar_t *name : kViperSlots) {
      RegValue current = ReadValue(key, name);
      RegValue stripped = StripViper(current);
      if (!current.present || stripped.data == current.data) {
        continue;
      }
      if (stripped.present) {
        WriteValue(key, name, stripped);
      } else {
        RegDeleteValueW(key, name);
      }
    }
  }

  RegCloseKey(key);
  return true;
}

} // namespace apo_registry
