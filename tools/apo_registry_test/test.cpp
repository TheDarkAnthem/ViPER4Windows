#include "windows.h"
#include "apo_registry_core.h"
#include <cstdio>
using namespace apo_registry;
static const std::wstring V = L"{B5A2C3D4-E6F7-4A8B-9C0D-1E2F3A4B5C6D}";
static const std::wstring FX = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},";
static const std::wstring MODES = L"{d3993a3f-99c2-4402-b5ec-a92a0367664b},";
static const std::wstring DIS = L"{1da5d803-d492-4edd-8c23-e0c0ffee7f0e},5";
static const std::wstring DEF = L"{C18E2F7E-933D-4965-B7D1-1EEF228D2AF3}";
static int fails = 0;
#define CHECK(c) do { if (!(c)) { printf("  FAIL line %d: %s\n", __LINE__, #c); fails++; } } while (0)
static std::wstring fx(const std::wstring &ep) { return Low(L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\MMDevices\\Audio\\Render\\" + ep + L"\\FxProperties"); }
static std::wstring bk(const std::wstring &ep) { return Low(L"SOFTWARE\\ViPER4Windows\\Backup\\" + ep); }
static FakeVal sz(const std::wstring &s) { FakeVal v{REG_SZ, {}}; v.data.resize((s.size() + 1) * sizeof(wchar_t)); memcpy(v.data.data(), s.c_str(), v.data.size()); return v; }
static FakeVal msz(std::vector<std::wstring> items) { std::vector<wchar_t> c; for (auto &s : items) { c.insert(c.end(), s.begin(), s.end()); c.push_back(0); } c.push_back(0);
  FakeVal v{REG_MULTI_SZ, {}}; v.data.resize(c.size() * sizeof(wchar_t)); memcpy(v.data.data(), c.data(), v.data.size()); return v; }
static FakeVal dw(DWORD d) { FakeVal v{REG_DWORD, {}}; v.data.resize(4); memcpy(v.data.data(), &d, 4); return v; }
static bool has(const std::wstring &ep, const std::wstring &n) { return Reg().keys[fx(ep)].count(Low(n)); }
static bool eq(const std::wstring &ep, const std::wstring &n, const FakeVal &want) { auto &m = Reg().keys[fx(ep)]; auto it = m.find(Low(n)); return it != m.end() && it->second.type == want.type && it->second.data == want.data; }
static bool same(const std::map<std::wstring, FakeVal> &a, const std::map<std::wstring, FakeVal> &b) {
  if (a.size() != b.size()) return false;
  for (auto &kv : a) { auto it = b.find(kv.first); if (it == b.end() || it->second.type != kv.second.type || it->second.data != kv.second.data) return false; }
  return true; }

int main() {
  std::wstring err;

  printf("1. vendor endpoint: every mode, mode switching, exact restore\n");
  { std::wstring ep = L"{A}"; auto &k = Reg().keys[fx(ep)];
    k[Low(FX + L"0")] = sz(L"{00000000-0000-0000-0000-000000000000}");
    k[Low(FX + L"1")] = sz(L"{LFX-ORIG}"); k[Low(FX + L"2")] = sz(L"{GFX-ORIG}"); k[Low(FX + L"3")] = sz(L"{UI}");
    k[Low(FX + L"5")] = sz(L"{SFX-ORIG}"); k[Low(FX + L"6")] = sz(L"{MFX-ORIG}"); k[Low(FX + L"7")] = sz(L"{EFX-ORIG}");
    k[Low(FX + L"14")] = msz({L"{MFX-A}", L"{MFX-B}"});
    k[Low(MODES + L"5")] = msz({DEF}); k[Low(MODES + L"6")] = msz({DEF, L"{OTHER-MODE}"}); k[Low(DIS)] = dw(1);
    auto original = k;
    CHECK(RegisterEndpoint(ep, Mode::kSfxMfx, &err));
    CHECK(eq(ep, FX + L"5", sz(V)) && eq(ep, FX + L"6", sz(V)) && eq(ep, FX + L"13", msz({V})) && eq(ep, FX + L"14", msz({V})));
    CHECK(eq(ep, FX + L"1", sz(L"{LFX-ORIG}")) && eq(ep, FX + L"2", sz(L"{GFX-ORIG}")) && eq(ep, FX + L"7", sz(L"{EFX-ORIG}")));
    CHECK(eq(ep, MODES + L"6", msz({DEF, L"{OTHER-MODE}"})));  // existing mode list untouched
    CHECK(!has(ep, DIS) && eq(ep, FX + L"3", sz(L"{UI}")));
    CHECK(RegisterEndpoint(ep, Mode::kLfxGfx, &err));
    CHECK(eq(ep, FX + L"1", sz(V)) && eq(ep, FX + L"2", sz(V)));
    CHECK(!has(ep, FX + L"5") && !has(ep, FX + L"6") && !has(ep, FX + L"7") && !has(ep, FX + L"13") && !has(ep, FX + L"14") && !has(ep, FX + L"15"));
    CHECK(RegisterEndpoint(ep, Mode::kGfx, &err));
    CHECK(eq(ep, FX + L"1", sz(L"{LFX-ORIG}")) && eq(ep, FX + L"2", sz(V)) && !has(ep, FX + L"5") && !has(ep, FX + L"14"));
    CHECK(RegisterEndpoint(ep, Mode::kMfx, &err));
    CHECK(eq(ep, FX + L"5", sz(L"{SFX-ORIG}")) && eq(ep, FX + L"6", sz(V)) && eq(ep, FX + L"14", msz({V})) && !has(ep, FX + L"13"));
    CHECK(eq(ep, FX + L"1", sz(L"{LFX-ORIG}")) && eq(ep, FX + L"2", sz(L"{GFX-ORIG}")));
    CHECK(Reg().keys.count(bk(ep)));
    CHECK(UnregisterEndpoint(ep, &err));
    CHECK(same(Reg().keys[fx(ep)], original));
    CHECK(!Reg().keys.count(bk(ep))); }

  printf("2. endpoint an older build registered, no mode list (the Bluetooth case)\n");
  { std::wstring ep = L"{B}"; auto &k = Reg().keys[fx(ep)];
    k[Low(FX + L"0")] = sz(L"{00000000-0000-0000-0000-000000000000}");
    k[Low(FX + L"1")] = sz(L"{LFX-ORIG}"); k[Low(FX + L"2")] = sz(L"{GFX-ORIG}");
    k[Low(FX + L"5")] = sz(V); k[Low(FX + L"6")] = sz(V); k[Low(FX + L"13")] = msz({V}); k[Low(FX + L"14")] = msz({V});
    CHECK(RegisterEndpoint(ep, Mode::kSfxMfx, &err));
    CHECK(eq(ep, MODES + L"5", msz({DEF})) && eq(ep, MODES + L"6", msz({DEF})));  // the write upstream never made
    CHECK(Reg().keys[bk(ep)].size() == 3);  // ,0 ,1 ,2 only: ViPER's own values are not "originals"
    CHECK(RegisterEndpoint(ep, Mode::kLfxGfx, &err));
    CHECK(eq(ep, FX + L"1", sz(V)) && eq(ep, FX + L"2", sz(V)) && !has(ep, FX + L"5") && !has(ep, FX + L"13"));
    CHECK(UnregisterEndpoint(ep, &err));
    CHECK(Reg().keys[fx(ep)].size() == 3 && eq(ep, FX + L"1", sz(L"{LFX-ORIG}")) && eq(ep, FX + L"2", sz(L"{GFX-ORIG}"))); }

  printf("3. endpoint with no FxProperties key at all\n");
  { std::wstring ep = L"{C}";
    CHECK(RegisterEndpoint(ep, Mode::kGfx, &err));
    CHECK(Reg().keys[fx(ep)].size() == 2 && eq(ep, FX + L"2", sz(V)) && has(ep, FX + L"0"));
    CHECK(UnregisterEndpoint(ep, &err));
    CHECK(Reg().keys[fx(ep)].empty());
    CHECK(UnregisterEndpoint(L"{NEVER-EXISTED}", &err)); }

  printf("4. unregister with no backup (registered by an older build)\n");
  { std::wstring ep = L"{D}"; auto &k = Reg().keys[fx(ep)];
    k[Low(FX + L"5")] = sz(V); k[Low(FX + L"6")] = sz(L"{VENDOR-MFX}"); k[Low(FX + L"13")] = msz({V}); k[Low(FX + L"14")] = msz({V, L"{VENDOR-MFX}"});
    CHECK(UnregisterEndpoint(ep, &err));
    CHECK(!has(ep, FX + L"5") && !has(ep, FX + L"13") && eq(ep, FX + L"6", sz(L"{VENDOR-MFX}")) && eq(ep, FX + L"14", msz({L"{VENDOR-MFX}"}))); }

  printf("5. TrustedInstaller-owned key: ownership is taken, then the write goes through\n");
  { std::wstring ep = L"{E}"; Reg().keys[fx(ep)][Low(FX + L"2")] = sz(L"{GFX-ORIG}"); Reg().locked.insert(fx(ep));
    CHECK(RegisterEndpoint(ep, Mode::kLfxGfx, &err));
    CHECK(eq(ep, FX + L"1", sz(V)) && eq(ep, FX + L"2", sz(V)));
    CHECK(UnregisterEndpoint(ep, &err));
    CHECK(!has(ep, FX + L"1") && eq(ep, FX + L"2", sz(L"{GFX-ORIG}"))); }

  printf("6. mode names\n");
  { Mode m; CHECK(ParseMode("sfx_mfx", &m) && m == Mode::kSfxMfx); CHECK(ParseMode("mfx", &m) && m == Mode::kMfx);
    CHECK(ParseMode("lfx_gfx", &m) && m == Mode::kLfxGfx); CHECK(ParseMode("gfx", &m) && m == Mode::kGfx); CHECK(!ParseMode("nope", &m)); }

  printf(fails ? "\n%d CHECK(S) FAILED\n" : "\nall checks passed\n", fails);
  return fails ? 1 : 0;
}
