#pragma once
#include "windows.h"
enum { SE_REGISTRY_KEY = 4, OWNER_SECURITY_INFORMATION = 1, DACL_SECURITY_INFORMATION = 4, PROTECTED_DACL_SECURITY_INFORMATION = (int) 0x80000000 };
enum { SET_ACCESS = 2, SUB_CONTAINERS_AND_OBJECTS_INHERIT = 3, TRUSTEE_IS_SID = 0, TRUSTEE_IS_USER = 1, TRUSTEE_IS_GROUP = 2 };
struct TRUSTEE_W { int TrusteeForm; int TrusteeType; LPWCH ptstrName; };
struct EXPLICIT_ACCESS_W { DWORD grfAccessPermissions; int grfAccessMode; DWORD grfInheritance; TRUSTEE_W Trustee; };
inline LSTATUS SetEntriesInAclW(DWORD, EXPLICIT_ACCESS_W *, PACL, PACL *acl) { *acl = nullptr; return ERROR_SUCCESS; }
inline LSTATUS SetSecurityInfo(HKEY k, int, int info, PSID, PSID, PACL, PACL) {
  if (info & OWNER_SECURITY_INFORMATION) Reg().owned.insert(k->path);
  if (info & DACL_SECURITY_INFORMATION) Reg().locked.erase(k->path);  // DACL rewritten -> writable
  return ERROR_SUCCESS; }
