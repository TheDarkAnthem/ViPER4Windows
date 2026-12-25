// Minimal fake of the Win32 pieces apo_registry_core.cpp uses, backed by an
// in-memory registry, so the registration logic can be exercised off Windows.
#pragma once
#include <cstdint>
#include <cstring>
#include <cwchar>
#include <cwctype>
#include <map>
#include <set>
#include <string>
#include <vector>
typedef uint32_t DWORD; typedef uint8_t BYTE; typedef long LSTATUS; typedef DWORD REGSAM;
typedef void *HANDLE; typedef void *PSID; typedef void *PACL; typedef wchar_t *LPWCH; typedef int BOOL;
struct FakeKey { std::wstring path; REGSAM access; }; typedef FakeKey *HKEY;
#define HKEY_LOCAL_MACHINE ((HKEY) nullptr)
#define FALSE 0
enum { ERROR_SUCCESS = 0, ERROR_FILE_NOT_FOUND = 2, ERROR_ACCESS_DENIED = 5, ERROR_NOT_ALL_ASSIGNED = 1300 };
enum { KEY_QUERY_VALUE = 1, KEY_SET_VALUE = 2, KEY_WOW64_64KEY = 0x100, WRITE_DAC = 0x40000, WRITE_OWNER = 0x80000, KEY_ALL_ACCESS = 0xF003F };
enum { REG_NONE = 0, REG_SZ = 1, REG_DWORD = 4, REG_MULTI_SZ = 7 };
enum { REG_OPTION_NON_VOLATILE = 0, REG_CREATED_NEW_KEY = 1, REG_OPENED_EXISTING_KEY = 2 };
enum { FORMAT_MESSAGE_FROM_SYSTEM = 0x1000 };
struct FakeVal { DWORD type; std::vector<BYTE> data; };
struct FakeReg {
  std::map<std::wstring, std::map<std::wstring, FakeVal>> keys;
  std::set<std::wstring> locked;  // TrustedInstaller-owned until the DACL is rewritten
  std::set<std::wstring> owned;   // ownership taken: WRITE_DAC is allowed, writes still are not
};
inline FakeReg &Reg() { static FakeReg r; return r; }
inline std::wstring Low(std::wstring s) { for (auto &c : s) c = towlower(c); return s; }
inline int _wcsicmp(const wchar_t *a, const wchar_t *b) { return Low(a).compare(Low(b)); }
inline DWORD FormatMessageW(DWORD, void *, DWORD, DWORD, wchar_t *, DWORD, void *) { return 0; }
inline LSTATUS RegOpenKeyExW(HKEY, const wchar_t *p, DWORD, REGSAM sam, HKEY *out) {
  auto k = Low(p); if (!Reg().keys.count(k)) return ERROR_FILE_NOT_FOUND;
  if (Reg().locked.count(k) && (sam & KEY_SET_VALUE)) return ERROR_ACCESS_DENIED;
  if (Reg().locked.count(k) && (sam & WRITE_DAC) && !Reg().owned.count(k)) return ERROR_ACCESS_DENIED;
  *out = new FakeKey{k, sam}; return ERROR_SUCCESS; }
inline LSTATUS RegCreateKeyExW(HKEY r, const wchar_t *p, DWORD, void *, DWORD, REGSAM sam, void *, HKEY *out, DWORD *dispo) {
  auto k = Low(p); bool existed = Reg().keys.count(k); Reg().keys[k];
  if (dispo) *dispo = existed ? REG_OPENED_EXISTING_KEY : REG_CREATED_NEW_KEY;
  return RegOpenKeyExW(r, p, 0, sam, out); }
inline LSTATUS RegCloseKey(HKEY k) { delete k; return ERROR_SUCCESS; }
inline LSTATUS RegQueryValueExW(HKEY k, const wchar_t *n, void *, DWORD *type, BYTE *data, DWORD *size) {
  if (!(k->access & KEY_QUERY_VALUE)) return ERROR_ACCESS_DENIED;  // same rule as Windows
  auto &vals = Reg().keys[k->path]; auto it = vals.find(Low(n)); if (it == vals.end()) return ERROR_FILE_NOT_FOUND;
  if (type) *type = it->second.type;
  if (data && size) memcpy(data, it->second.data.data(), it->second.data.size());
  if (size) *size = (DWORD) it->second.data.size();
  return ERROR_SUCCESS; }
inline LSTATUS RegSetValueExW(HKEY k, const wchar_t *n, DWORD, DWORD type, const BYTE *data, DWORD size) {
  if (!(k->access & KEY_SET_VALUE)) return ERROR_ACCESS_DENIED;
  Reg().keys[k->path][Low(n)] = FakeVal{type, std::vector<BYTE>(data, data + size)}; return ERROR_SUCCESS; }
inline LSTATUS RegDeleteValueW(HKEY k, const wchar_t *n) {
  if (!(k->access & KEY_SET_VALUE)) return ERROR_ACCESS_DENIED;
  return Reg().keys[k->path].erase(Low(n)) ? ERROR_SUCCESS : ERROR_FILE_NOT_FOUND; }
inline LSTATUS RegDeleteKeyExW(HKEY, const wchar_t *p, REGSAM, DWORD) { return Reg().keys.erase(Low(p)) ? ERROR_SUCCESS : ERROR_FILE_NOT_FOUND; }
// security + token stubs
struct LUID { DWORD lo, hi; }; struct LUID_AND_ATTRIBUTES { LUID Luid; DWORD Attributes; };
struct TOKEN_PRIVILEGES { DWORD n; LUID_AND_ATTRIBUTES p[1]; }; typedef TOKEN_PRIVILEGES *PTOKEN_PRIVILEGES;
enum { TOKEN_ADJUST_PRIVILEGES = 0x20, TOKEN_QUERY = 8, SE_PRIVILEGE_ENABLED = 2 };
#define SE_TAKE_OWNERSHIP_NAME L"SeTakeOwnershipPrivilege"
#define SE_RESTORE_NAME L"SeRestorePrivilege"
#define SE_BACKUP_NAME L"SeBackupPrivilege"
inline HANDLE GetCurrentProcess() { return nullptr; }
inline BOOL OpenProcessToken(HANDLE, DWORD, HANDLE *t) { *t = nullptr; return 1; }
inline BOOL LookupPrivilegeValueW(const wchar_t *, const wchar_t *, LUID *) { return 1; }
inline BOOL AdjustTokenPrivileges(HANDLE, BOOL, PTOKEN_PRIVILEGES, DWORD, void *, void *) { return 1; }
inline DWORD GetLastError() { return 0; }
inline BOOL CloseHandle(HANDLE) { return 1; }
inline void *LocalFree(void *) { return nullptr; }
