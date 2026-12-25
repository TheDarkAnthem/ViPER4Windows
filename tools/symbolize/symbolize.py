"""Resolve flutter_windows.dll offsets from a crash dump to function names.

Usage: python symbolize.py <dir with flutter_windows.dll and its .pdb> <offsets file>
Offsets file: lines of "<label> 0x<offset>", offsets relative to the DLL base.
Uses dbghelp.dll, which ships with Windows.
"""
import ctypes, struct, sys
from ctypes import wintypes

engine_dir, offsets_file = sys.argv[1], sys.argv[2]
dll = engine_dir + r"\flutter_windows.dll"

raw = open(dll, "rb").read(4096)
pe = struct.unpack_from("<I", raw, 0x3C)[0]
print("flutter_windows.dll PE timestamp:", struct.unpack_from("<I", raw, pe + 8)[0])

dbghelp = ctypes.WinDLL("dbghelp.dll")
h = wintypes.HANDLE(0xF1A7)  # any unique value works as a "process" handle
SYMOPT_UNDNAME, SYMOPT_LOAD_LINES, SYMOPT_DEFERRED_LOADS = 0x2, 0x10, 0x4
dbghelp.SymSetOptions.argtypes = [wintypes.DWORD]
dbghelp.SymSetOptions(SYMOPT_UNDNAME | SYMOPT_LOAD_LINES)
dbghelp.SymInitializeW.argtypes = [wintypes.HANDLE, wintypes.LPCWSTR, wintypes.BOOL]
if not dbghelp.SymInitializeW(h, engine_dir, False):
    raise SystemExit("SymInitialize failed %d" % ctypes.GetLastError())
BASE = 0x180000000
dbghelp.SymLoadModuleExW.restype = ctypes.c_uint64
dbghelp.SymLoadModuleExW.argtypes = [wintypes.HANDLE, wintypes.HANDLE, wintypes.LPCWSTR, wintypes.LPCWSTR,
                                     ctypes.c_uint64, wintypes.DWORD, ctypes.c_void_p, wintypes.DWORD]
if not dbghelp.SymLoadModuleExW(h, None, dll, None, BASE, 0, None, 0):
    raise SystemExit("SymLoadModuleEx failed %d" % ctypes.GetLastError())

MAX_NAME = 1024
class SYMBOL_INFOW(ctypes.Structure):
    _fields_ = [("SizeOfStruct", wintypes.ULONG), ("TypeIndex", wintypes.ULONG), ("Reserved", ctypes.c_uint64 * 2),
                ("Index", wintypes.ULONG), ("Size", wintypes.ULONG), ("ModBase", ctypes.c_uint64),
                ("Flags", wintypes.ULONG), ("Value", ctypes.c_uint64), ("Address", ctypes.c_uint64),
                ("Register", wintypes.ULONG), ("Scope", wintypes.ULONG), ("Tag", wintypes.ULONG),
                ("NameLen", wintypes.ULONG), ("MaxNameLen", wintypes.ULONG), ("Name", wintypes.WCHAR * MAX_NAME)]
class IMAGEHLP_LINEW64(ctypes.Structure):
    _fields_ = [("SizeOfStruct", wintypes.DWORD), ("Key", ctypes.c_void_p), ("LineNumber", wintypes.DWORD),
                ("FileName", wintypes.LPWSTR), ("Address", ctypes.c_uint64)]
dbghelp.SymFromAddrW.argtypes = [wintypes.HANDLE, ctypes.c_uint64, ctypes.POINTER(ctypes.c_uint64), ctypes.POINTER(SYMBOL_INFOW)]
dbghelp.SymGetLineFromAddrW64.argtypes = [wintypes.HANDLE, ctypes.c_uint64, ctypes.POINTER(wintypes.DWORD), ctypes.POINTER(IMAGEHLP_LINEW64)]

def lookup(offset):
    sym = SYMBOL_INFOW(); sym.SizeOfStruct = ctypes.sizeof(SYMBOL_INFOW) - MAX_NAME * 2 + 2; sym.MaxNameLen = MAX_NAME
    disp = ctypes.c_uint64(0)
    if not dbghelp.SymFromAddrW(h, BASE + offset, ctypes.byref(disp), ctypes.byref(sym)):
        return "?? (err %d)" % ctypes.GetLastError()
    text = "%s+0x%x" % (sym.Name, disp.value)
    line = IMAGEHLP_LINEW64(); line.SizeOfStruct = ctypes.sizeof(IMAGEHLP_LINEW64); d32 = wintypes.DWORD(0)
    if dbghelp.SymGetLineFromAddrW64(h, BASE + offset, ctypes.byref(d32), ctypes.byref(line)):
        text += "  [%s:%d]" % (line.FileName.replace("\\", "/").split("/flutter/")[-1], line.LineNumber)
    return text

for row in open(offsets_file):
    parts = row.split()
    if len(parts) != 2: continue
    label, off = parts[0], int(parts[1], 16)
    # stack slots hold return addresses: look up the call instruction before them
    probe = off if label == "RIP" else off - 1
    print("%-6s 0x%-8x %s" % (label, off, lookup(probe)))
