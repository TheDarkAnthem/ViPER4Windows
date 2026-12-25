# apo_registry_test

Exercises `ViPER4Windows/windows/runner/apo_registry_core.cpp` (endpoint
registration, mode switching, backup and restore) against a fake in-memory
registry. `shim/` stands in for the Win32 headers, so this builds and runs on
Linux or WSL. It checks the logic only, not how Windows reacts to the values.

```bash
cd tools/apo_registry_test
g++ -std=c++17 -isystem shim -I ../../ViPER4Windows/windows/runner \
    test.cpp ../../ViPER4Windows/windows/runner/apo_registry_core.cpp -o t && ./t
```
