# C++ Cross-Builder & Verification Harness

A containerized GNU Make and Docker Compose orchestration framework for building, cross-compiling, testing, and verifying C++17/20/23 projects across multiple build systems, compilers, Linux distributions, and CPU architectures -- without polluting the host OS with bespoke system dependencies.

## Key Capabilities

- Clean Host Isolation: Projects declare build-time and runtime system packages in `extra.builder.<os>` and `extra.runtime.<os>`. Compilations run inside ephemeral containers while clean binaries and logs are automatically copied back to the host.
- Dual Build Systems & Compilers: One-command switching between CMake and Bazel, and GCC and Clang (C++17 / C++20 / C++23), with stamp-file build caching.
- Cross-Compilation & Emulation: Native x86_64, QEMU user-mode emulation for aarch64, armhf, and riscv64, and bare-metal ARM Cortex-M (arm-none-eabi-gcc & clang++ --target=arm-none-eabi).
- Multi-Distro Matrix: Reproducible container environments across Ubuntu, Fedora, Arch Linux, Alpine, and Void Linux (glibc & musl).
- Static & Dynamic Verification: Integrated Cppcheck (MISRA), Valgrind Memcheck, ASan / UBSan / LSan, TSan, CTest, GoogleTest, and pre-commit hooks.

## Quick Start

```bash
# 1. Clone the harness together with the ready-to-run demo projects
git clone --recurse-submodules https://github.com/Portfolio2026/cpp_cross_builder_verifier_harness.git
cd cpp_cross_builder_verifier_harness

# 2. Link a demo (or your own C++ project directory)
make -f Makefile.host symlink-project demos/linux_x86_64_bazel_compliant

# 3. Build & run with AddressSanitizer inside an ephemeral Ubuntu container
make -f Makefile.host guest-run-asan COMPILER=clang

# 4. Cross-compile a bare-metal ARM Cortex-M firmware target
make -f Makefile.host symlink-project demos/baremetal_cortexm
make -f Makefile.host guest-build-cortexm COMPILER=gcc
```

## Companion Demo Suite

Ready-to-build validation fixtures (bare-metal Cortex-M, QEMU cross-targets, musl vs. glibc ABI tests, and Bazel layouts) live in cpp_demos_for_harness and are mounted at demos/.
