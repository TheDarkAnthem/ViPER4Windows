#pragma once
#include "windows.h"
inline BOOL ConvertStringSidToSidW(const wchar_t *, PSID *sid) { *sid = nullptr; return 1; }
