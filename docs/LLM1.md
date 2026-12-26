# AI Context Bootstrapper
## Purpose

`cpp_cross_builder_verifier_harness` is an external, zero-pollution C++ build, execution, and verification harness designed to validate standalone C++ projects across multiple Linux distributions, compilers, C++ standards, target CPU architectures, and dynamic analysis tools without modifying the target repository.

### Core Design Principles
* **Zero Target Repository Pollution:** The target C++ project remains a pure, standalone codebase (`CMakeLists.txt` and/or `MODULE.bazel` + `BUILD.bazel`, `src/`, `tests/`) with zero container, sanitizer, or harness boilerplate. It is bind-mounted **read-only** into `/workspace/project` inside ephemeral or interactive builder containers, while all build scratchpads (`/tmp/build`), caches (`ccache`, `bazel_repository_cache`, `make_cmake_3rdparty_cache`), and extracted runtime logs/binaries (`artifacts/`) stay isolated inside the harness.
* **Three Flexible Invocation Modes:**
  1. **Symlink Mode:** Symlink a target project directory to `./project_under_harness` inside the harness (`CPP_PROJECT_DIR := $(realpath project_under_harness)`).
  2. **Git Submodule Mode:** Embed the harness inside a target repository (`CPP_PROJECT_DIR ?= $(abspath ..)`).
  3. **System-Wide CLI Wrapper:** Run a lightweight host wrapper script from any project's working directory (`CPP_PROJECT_DIR="$(pwd)"`).
* **Multi-Dimensional Verification Matrix:**
  * **Guest Linux Environments:** Ubuntu, Fedora, Arch, and Void (plus Alpine/musl support where applicable).
  * **Compilers & Standards:** GCC and Clang across C++17, C++20, and C++23 (`Debug` `-O0` and `Release` `-O2`/`-O3`).
  * **Build Systems:** CMake and Bazel (delegating directly to the target project's native `CMakeLists.txt` and `BUILD.bazel`).
  * **Cross-Compilation & Emulation:** Native `x86_64`, user-space Linux cross-targets (`aarch64`, `armhf`, `riscv64`) executed via `qemu-user-static`, and bare-metal firmware compilation (`cortexm` via `arm-none-eabi`).
  * **Dynamic Analysis (Native `x86_64`):** AddressSanitizer (`ASan`), ThreadSanitizer (`TSan`), and Valgrind (`memcheck`, `cachegrind`, `callgrind`, `helgrind`, `massif`).
  * **Static Analysis:** Cppcheck for C++17, 20, 23 with the option to inlude MISRA via

    ```bash
    cat misra.json
    {
        "script": "/usr/lib/x86_64-linux-gnu/cppcheck/addons/misra.py",
        "args": [
            "--rule-texts=mk/config/misra_cpp_rules.txt"
        ]
    }
    ```

    but MISRA defaults to off because the rules are not yet sufficiently implemented:

    ```bash
    cat mk/config/misra_cpp_rules.txt
    Rule-4-5-1 Expressions with type bool shall not be used as operands to built-in operators.
    Rule-15-3-1 The final clause of a switch statement shall be a default clause.
    ```


## Directory Layout
* (where harness files live vs. /workspace/project vs. /tmp/build vs. artifacts/).

## Supported Matrix of Configurations
* (OSes, architectures, compilers, C++ standards, builders, sanitizers/Valgrind).

## Background Infrastructure
* (persistent named Docker volumes for Bazel/3rd-party caches, BAZELISK_HOME, CCACHE_DIR, QEMU user-mode emulation).

## CLI Entry Points & Guardrails
* (Makefile.host targets, cli_validation.mk rules).

# 11/21/2026

## Architecture & Implementation Reference (Current State)

### 1. Repository Topology
* **Harness Engine:** `~/Kod/Cpp/cpp_cross_builder_verifier_harness/`
* **Target Demo Suite:** `~/Kod/Cpp/cpp_demos_for_harness/`
  * `baremetal_cortexm/` — C++20 bare-metal firmware for ARM Cortex-M4 (`arm-none-eabi`), custom `.isr_vector` table, `.init_array` static ctor loop, RAII `CriticalSection`, SysTick timer, MMIO GPIO, and custom `linker.ld` (build-only; no QEMU user-mode execution).
  * `alpine_musl/` — C++20 POSIX/musl demo (`uname`, `clock_gettime`, `std::jthread` thread pool, `std::filesystem` roundtrip check). Compiles & runs on `x86_64`, `aarch64`, `armhf`, `riscv64` via musl toolchains.
  * `cross_linux/` — C++20 Linux kernel/glibc demo (`epoll`, `timerfd`, `eventfd`, RAII `FdGuard`, `gnu_get_libc_version`, `execinfo` backtrace). Compiles & runs on `x86_64`, `aarch64`, `armhf`, `riscv64` via glibc toolchains + QEMU.
  * `full_featured/` — Multi-library C++ project with unit/integration GTest suites (ported from `cpp_cross_builder_verifier_template`).

### 2. Container Mount & Path Contract
* **Supported Build Systems:** `cmake` and `bazel` only (`make` C++ builder removed; GNU Make is used solely for harness orchestration via `Makefile.host` and `docker/Makefile.guest`).
* **Host-to-Container Mounts (`docker/docker-compose.yml`):**
  * `..:/workspace/harness:Z` (working directory `/workspace/harness`)
  * `${CPP_PROJECT_DIR}:/workspace/project:ro,Z` (strictly read-only target C++ source tree)
  * Named volumes: `cmake_3rdparty_cache:/tmp/cmake_3rdparty_cache` and `bazel_repository_cache:/tmp/bazel_repository_cache`
* **`CPP_PROJECT_DIR` Resolution (`mk/config/settings.mk`):**
  * Inside container (`INSIDE_CONTAINER=true`): `/workspace/project`
  * On host: CLI override `CPP_PROJECT_DIR=...`, else `$(realpath $(CURDIR)/project_under_harness)` (symlink mode), else `$(abspath $(CURDIR)/..)` (submodule mode).
* **Target Convention (`mk/config/sources.mk`):**
  * Optional `-include $(CPP_PROJECT_DIR)/.harness.mk` for project-specific overrides (`BIN_APP_NAME`, `BAZEL_RUN_TARGET`, `BAZEL_UNIT_TARGET`, `BAZEL_INTEG_TARGET`, `BAZEL_TEST_TARGET`).
  * Defaults: `BIN_APP_NAME ?= main`, `BAZEL_RUN_TARGET ?= //:main`.
* **Read-Only Target Safeguards:**
  * CMake configures out-of-source via `cmake -S $(CPP_PROJECT_DIR) -B $(OUT_DIR)` and executes directly via `$(QEMU_RUNNER) $(BIN_APP_PATH)` (no custom `run` target required in target `CMakeLists.txt`).
  * Bazel executes via `cd $(CPP_PROJECT_DIR) && bazel $(BAZEL_STARTUP) ... $(BAZEL_BUILD_FLAGS)` with `--lockfile_mode=off` and `--symlink_prefix=/tmp/symlinks/bazel-` so zero files are written into `/workspace/project`.

### 3. Next Pending Milestones
1. Audit remaining harness files (`mk/rules/cli_validation.mk`, `mk/builders/analyser.mk`, `mk/verification/*.mk`, `docker/Dockerfile.*`) for any leftover template paths or `make` builder references.
2. Add `CMakeLists.txt`, `MODULE.bazel`, and `BUILD.bazel` to `baremetal_cortexm/`, `alpine_musl/`, and `cross_linux/` (ensuring CMake outputs binaries to `${CMAKE_BINARY_DIR}/bin/main`).
3. Add `docker/Dockerfile.alpine` + `GUEST_OS=alpine` support in `mk/config/settings.mk`.
4. Port `full_featured/` and test all 3 invocation modes (symlink `./project_under_harness`, git submodule, and `harness-run` CLI wrapper).
