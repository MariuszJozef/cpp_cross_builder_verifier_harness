# AI Context Bootstrapper

## Purpose

`cpp_cross_builder_verifier_harness` is an external, zero-pollution C++ build, execution, and verification harness designed to validate standalone C++ projects across multiple Linux distributions, compilers, C++ standards, target CPU architectures, and dynamic analysis tools without modifying the target repository.

### Core Design Principles
* **Zero Target Repository Pollution:** The target C++ project remains a pure, standalone codebase (`CMakeLists.txt` and/or `MODULE.bazel` + `BUILD.bazel`, `src/`, `tests/`) with zero container, sanitizer, or harness boilerplate. It is bind-mounted **read-only** into `/workspace/project/$(CPP_PROJECT_NAME)` inside ephemeral or interactive builder containers, while all build scratchpads (`/tmp/build`), caches (`ccache`, `bazel_repository_cache`, `cmake_3rdparty_cache`), logs (`logs/`), and extracted runtime logs/binaries (`artifacts/`) stay isolated inside the harness.
* **Three Flexible Invocation Modes:**
  1. **Symlink Mode:** Symlink a target project directory to `./project_under_harness` inside the harness (`make -f Makefile.host symlink-project <index | /path/to/project>`).
  2. **Git Submodule Mode:** Embed the harness inside a target repository (`CPP_PROJECT_DIR := $(abspath $(CURDIR)/..)`).
  3. **System-Wide CLI Wrapper:** Run a lightweight host wrapper script from any project's working directory (`CPP_PROJECT_DIR="$(pwd)"`).
* **Multi-Dimensional Verification Matrix:**
  * **Guest Linux Environments:** Ubuntu (`24.04`), Fedora (`42`), Arch (`latest`), Void (`OS_VER=glibc` and `OS_VER=musl`), and Alpine (`latest`).
  * **Compilers & Standards:** GCC and Clang across C++17, C++20, and C++23 (`Debug` `-O0` and `Release` `-O2`/`-O3`).
  * **Build Systems:** `cmake` and `bazel` only (`make` C++ builder removed; GNU Make is used solely for harness orchestration via `Makefile.host` and `docker/Makefile.guest`).
  * **Cross-Compilation & Emulation:** Native `x86_64`, QEMU user-space Linux cross-targets (`QEMU_CROSS_ARCHES := aarch64 armhf riscv64`) executed via `qemu-user-static`, and bare-metal firmware compilation (`cortexm` via `arm-none-eabi`, build-only).
  * **Dynamic Analysis (Native `x86_64`):** AddressSanitizer (`ASan`), ThreadSanitizer (`TSan`), and Valgrind (`memcheck`, `cachegrind`, `callgrind`, `helgrind`, `massif`).
  * **Static Analysis & Formatting:** `cppcheck` (`cppcheck-17`, `cppcheck-20`, `cppcheck-23`, optional `MISRA=true` via `misra.json`), `untabify`, and `format` (`FORMAT_CPP_PROJECT ?= false` opt-in).

---

## Architecture & Implementation Reference (Current State: 11/29/2026)

### 1. Repository Topology
* **Harness Engine:** `~/Kod/Cpp/cpp_cross_builder_verifier_harness/`
  * `Makefile.host` (host orchestrator + `symlink-project` selector reading `mk/config/projects.list`)
  * `docker/Makefile.guest` (in-container build/run/test/check driver)
  * `docker/docker-compose.yml` & `docker/Dockerfile.{ubuntu,fedora,arch,void,alpine}`
  * `mk/config/{settings.mk,sources.mk,projects.list,misra_cpp_rules.txt}`
  * `mk/rules/{utils.mk,cli_validation.mk,layout.mk,orchestration.mk,common.mk,banners.mk}`
  * `mk/builders/{flags.mk,cmake.mk,bazel.mk,analyser.mk}`
  * `mk/verification/{verify.mk,verify_engine.mk,verify_suites.mk,verify_summary.mk}`
* **Target Demo Suite (`~/Kod/Cpp/cpp_demos_for_harness/`):**
  1. `baremetal_cortexm/` — C++20 bare-metal firmware for ARM Cortex-M4 (`arm-none-eabi`), custom `.isr_vector` table (`const`), `.init_array` static ctor loop, RAII `CriticalSection`, SysTick timer, MMIO GPIO, weak Newlib syscall stubs, `std::__glibcxx_assert_fail`, and custom `linker.ld` (`PROVIDE(end = .);`, `.ARM.exidx`). **Verified 100% green across all 6 OS environments (`alpine:latest`, `void:musl`, `void:glibc`, `ubuntu:24.04`, `fedora:42`, `arch:latest`) × `cmake`/`bazel` × `gcc`/`clang` × `debug`/`release`.**
  2. `linux_aarch64_armhf_riscv64/` — C++20 Linux kernel/glibc demo (`epoll`, `timerfd`, `eventfd`, RAII `FdGuard`, `gnu_get_libc_version`, `execinfo` backtrace). Compiles & runs on `x86_64`, `aarch64`, `armhf`, `riscv64` via `glibc` cross-toolchains + QEMU (`ubuntu:24.04`, `void:glibc`).
  3. `linux_musl_vs_glibc/` — Unified C++20 Linux demo adapting via `#if defined(__GLIBC__)` (`gnu_get_libc_version` + `execinfo` backtrace on `glibc` vs strict POSIX fallback on `musl`), `CLOCK_MONOTONIC` timer, and `std::filesystem` roundtrip check. Runs across `x86_64`, `aarch64`, `armhf`, `riscv64` on both `musl` and `glibc`.
  4. `linux_x86_64_bazel_compliant/` *(to port from template)* — Links `zlib`, `nlohmann_json`, `alpaca` under both CMake and Bazel.
  5. `linux_x86_64_bazel_non_compliant/` *(to port from template)* — Links `zlib`, `nlohmann_json`, `alpaca`, `fmt`, `spdlog` (CMake-only; no Bazel files).

### 2. Container Mount & Path Contract
* **Selective Host-to-Container Mounts (`docker/docker-compose.yml` — zero host symlink leakage):**
  * `../mk:/workspace/harness/mk:ro,Z`
  * `./Makefile.guest:/workspace/harness/Makefile.guest:ro,Z`
  * `../misra.json:/workspace/harness/misra.json:ro,Z`, `../.bazelrc:/workspace/harness/.bazelrc:ro,Z`, `../.clang-format:/workspace/harness/.clang-format:ro,Z`
  * `../scripts/cli_hotkeys/guest_interactive:/workspace/harness/scripts/cli_hotkeys/guest_interactive:ro,Z`
  * `../artifacts:/workspace/harness/artifacts:Z`, `../logs:/workspace/harness/logs:Z`, `../.ccache:/workspace/harness/.ccache:Z`
  * `${CPP_PROJECT_DIR}:/workspace/project/${CPP_PROJECT_NAME}:ro,Z` (read-only target project)
  * Named volumes: `cmake_3rdparty_cache:/tmp/cmake_3rdparty_cache` and `bazel_repository_cache:/tmp/bazel_repository_cache`
* **`CPP_PROJECT_DIR` & `CPP_PROJECT_NAME` Resolution (`mk/config/sources.mk`):**
  * Inside container (`INSIDE_CONTAINER=true`): `CPP_PROJECT_DIR ?= /workspace/project/$(CPP_PROJECT_NAME)`
  * On host: CLI override `CPP_PROJECT_DIR=...`, else `$(realpath $(CURDIR)/project_under_harness)` (symlink mode), else `$(abspath $(CURDIR)/..)` (submodule mode).
  * `CPP_PROJECT_NAME ?= $(notdir $(patsubst %/,%,$(CPP_PROJECT_DIR)))`
  * Optional `-include $(CPP_PROJECT_DIR)/.harness.mk` for project-specific overrides (`BIN_APP_NAME`, `BAZEL_RUN_TARGET`, `BAZEL_UNIT_TARGET`, `BAZEL_INTEG_TARGET`, `BAZEL_TEST_TARGET`).
* **Output & Artifact Directory Layout (`mk/rules/layout.mk`):**
  * Build tree: `./build/$(CPP_PROJECT_NAME)/$(OUT_SUBDIR)` on host, `/tmp/build/$(CPP_PROJECT_NAME)/$(OUT_SUBDIR)` in container.
  * Artifacts: `artifacts/$(CPP_PROJECT_NAME)/$(ENV_CTX1)/$(OUT_SUBDIR)` where `ENV_CTX1` is `host` or `$(GUEST_OS)_$(OS_VER)`.
  * Bazel roots: `root_$(ENV_CTX2)_$(COMPILER)_$(SANITIZER)...` (where `ENV_CTX2 := $(ENV_CTX1)_$(RUN_ARCH)`) and per-OS `--install_base=$(BAZEL_ROOT_BASE)/install_base_$(GUEST_OS)_$(OS_VER)`.

### 3. Key Toolchain & Cross-Compilation Details Solved
* **CLI Guardrails (`mk/rules/cli_validation.mk`):**
  * Prohibits top-level CLI `SANITIZER=...` and `ARCH=...` overrides (gated on `ifeq ($(_SYNOPSIS_FIRED),)` so sub-make propagation works cleanly).
  * Resolves `ARCH` directly from `_GOAL_ARCH` (`%-<arch>`) so `.synopsis` and `flags.mk` see the target architecture on the very first invocation.
  * Blocks `QEMU_CROSS_ARCHES` (`aarch64`, `armhf`, `riscv64`) on `fedora`, `arch`, and `alpine` (which only support `native` and `cortexm`).
  * Validates `CPP_PROJECT_DIR` existence and presence of `CMakeLists.txt` (for `cmake`) or both `MODULE.bazel` and `BUILD.bazel` (for `bazel`).
* **Unified Cross-Compilation (`mk/builders/flags.mk` & `mk/builders/bazel.mk`):**
  * **Sysroot Policy (`flags.mk`):** Only Void's Bootlin `riscv64` tarball under `/opt/riscv64-linux-musl-cross` passes `--sysroot=...` (`CROSS_SYSROOT_FLAG`). Standard `/usr/$(TARGET_TRIPLET)` toolchains on Ubuntu, Void, Fedora, Arch, and Alpine use their built-in sysroot paths (avoiding Ubuntu's double-prefixed `/usr/<triplet>/lib/libm.a` linker-script error).
  * **Bazel Cross-Toolchain Isolation (`ensure-cross-toolchain` in `bazel.mk`):**
    * **GCC Cross (`IS_GCC_CROSS` — `cortexm` and `QEMU_CROSS_ARCHES`):** Symlinks target `CC`, `CXX`, `ld`, and `ld.bfd` into `/tmp/bazel-gcc-cross-bin` (with `--linkopt="-fuse-ld=bfd"` on Linux user-space targets) so Bazel's auto-injected `-B/tmp/bazel-gcc-cross-bin` always finds the target linker instead of host `/usr/bin/ld` or `/usr/sbin/ld` (and never switches to `ld.gold`).
    * **Clang Cross (`IS_CLANG_CROSS` — `cortexm` and `QEMU_CROSS_ARCHES`):** Generates `/tmp/clang-cross` wrapping `$(ABS_CXX)` with `--target=...` (plus `-nostdinc -nostdinc++ $(ARM_CXX_INCLUDE)` for `cortexm`) so Bazel's `unix_cc_toolchain` discovers target builtin headers during probing.
  * **Void `musl` `riscv64` Toolchain (`docker/Dockerfile.void`):**
    * Void `xbps` provides `cross-aarch64-linux-musl` and `cross-armv7l-linux-musleabihf`, while `riscv64-linux-musl-cross.tgz` from `musl.cc` is unpacked into `/opt/riscv64-linux-musl-cross` (`QEMU_LD_PREFIX` resolves to `/usr/riscv64-linux-musl` or `/usr/$(TARGET_TRIPLET)`).
  * **Hot-Build Output Consistency (`Makefile.guest` & `Makefile.host`):**
    * `build` and `host-build` include a silent `@:` no-op recipe so GNU Make never prints `Nothing to be done for 'build'` on sub-make cross targets (`build-cortexm`, `build-riscv64`, etc.).

## Next Pending Milestones
1. **Verify `linux_aarch64_armhf_riscv64` and `void:glibc` / `void:musl` QEMU sweeps** across `aarch64`, `armhf`, and `riscv64` (CMake & Bazel, GCC & Clang, Debug & Release).
2. **Test Ephemeral Container Targets (`guest-build*`, `guest-run-dev*`, `guest-run-prod`, `guest-run-memcheck`, `guest-run-asan`, `guest-run-tsan`)** from `Makefile.host` and polish any remaining guest banner spacing in `mk/rules/banners.mk`.
3. **Audit `mk/verification/verify*.mk`** (ensuring `_SYNOPSIS_FIRED` / `CPP_PROJECT_DIR` / `logs/` work cleanly) and run full verification sweeps.
4. **Port `linux_x86_64_bazel_compliant` and `linux_x86_64_bazel_non_compliant`** from `cpp_cross_builder_verifier_template` (including GTest unit/integration targets and runtime `.txt`/`.json` log extraction), and verify **Git Submodule mode** and **CLI wrapper script mode**.
