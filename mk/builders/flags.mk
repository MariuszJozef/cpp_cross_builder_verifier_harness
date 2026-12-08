# ==============================================================================
# TARGET & COMPILER PREDICATES
# ==============================================================================
IS_GCC          := $(filter gcc,$(COMPILER))
IS_CLANG        := $(filter clang,$(COMPILER))

IS_NATIVE       := $(filter native,$(ARCH))
IS_CORTEXM      := $(filter cortexm,$(ARCH))
IS_LINUX_CROSS  := $(filter $(QEMU_CROSS_ARCHES),$(ARCH))

IS_VOID_MUSL    := $(and $(filter void,$(GUEST_OS)),$(filter musl,$(OS_VER)))
IS_MUSL_TARGET  := $(if $(or $(filter alpine,$(GUEST_OS)),$(IS_VOID_MUSL)),true)

IS_ALPINE_RISCV64_GCC := $(and $(filter alpine,$(GUEST_OS)),$(filter riscv64,$(ARCH)),$(filter gcc,$(COMPILER)))

ifneq ($(IS_ALPINE_RISCV64_GCC),)
    # musl.cc's 2021 riscv64 toolchain defaults to PIE, producing broken static-pie (rcrt1.o) binaries under QEMU
    EXTRA_CXXFLAGS += -fno-pie
    EXTRA_CFLAGS   += -fno-pie
    EXTRA_LDFLAGS  += -no-pie
endif

# ==============================================================================
# ARCHITECTURE & CROSS-TOOLCHAIN SELECTION
# ==============================================================================
QEMU_RUNNER         :=
QEMU_LD_PREFIX      :=
CORTEXM_CFLAGS      :=
CORTEXM_LDFLAGS     :=
CROSS_SYSROOT_FLAG  :=
CROSS_LDFLAGS       :=

ifeq ($(IS_NATIVE),native)
    CC  := $(if $(IS_GCC),gcc,clang)
    CXX := $(if $(IS_GCC),g++,clang++)
    AR  := $(if $(IS_GCC),ar,llvm-ar)

else ifeq ($(IS_CORTEXM),cortexm)
    CC  := $(if $(IS_GCC),arm-none-eabi-gcc,clang --target=arm-none-eabi)
    CXX := $(if $(IS_GCC),arm-none-eabi-g++,clang++ --target=arm-none-eabi)
    AR  := $(if $(IS_GCC),arm-none-eabi-ar,llvm-ar)

    ifeq ($(IS_GCC),gcc)
        CORTEXM_CFLAGS  := -mcpu=cortex-m4 -mthumb
        CORTEXM_LDFLAGS := -mcpu=cortex-m4 -mthumb --specs=nosys.specs
    else
        # Query arm-none-eabi-g++ for its exact builtin C++ include paths across any distro layout.
        # Keep -isystem<path> glued without a space so Bazel's foreach does not split tokens.
        ARM_CXX_INCLUDE := $(shell arm-none-eabi-g++ -mcpu=cortex-m4 -mthumb -E -x c++ - -v < /dev/null 2>&1 | \
                             awk '/#include <...> search starts here:/{flag=1;next}/End of search list./{flag=0}flag' | \
                             xargs -r -n 1 readlink -f 2>/dev/null | sed 's/^/-isystem/' | tr '\n' ' ')
        ARM_LIBC_DIR    := $(dir $(shell arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -print-file-name=libc.a 2>/dev/null))
        ARM_CRT0_OBJ    := $(shell arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -print-file-name=crt0.o 2>/dev/null)
        ARM_MULTILIB    := $(dir $(shell arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -print-libgcc-file-name 2>/dev/null))
        ARM_LD_SCRIPT   := $(firstword $(wildcard $(ARM_LIBC_DIR)*.ld $(ARM_LIBC_DIR)../*.ld))

        CORTEXM_CFLAGS  := -mcpu=cortex-m4 -mthumb -fshort-enums -Wno-unused-command-line-argument \
                           -nostdinc -nostdinc++ $(ARM_CXX_INCLUDE)
        CORTEXM_LDFLAGS := -mcpu=cortex-m4 -mthumb -nostdlib --rtlib=libgcc \
                           $(if $(ARM_LD_SCRIPT),-T $(ARM_LD_SCRIPT)) \
                           -L$(ARM_LIBC_DIR) -L$(ARM_MULTILIB) \
                           $(ARM_MULTILIB)crti.o $(ARM_CRT0_OBJ) \
                           -lstdc++ -lm -lc -lnosys -lgcc $(ARM_MULTILIB)crtn.o
    endif

else ifneq ($(IS_LINUX_CROSS),)
    # Linux user-space cross targets: aarch64, armhf, riscv64
    ifeq ($(ARCH),aarch64)
        TARGET_TRIPLET := $(if $(IS_MUSL_TARGET),aarch64-linux-musl,aarch64-linux-gnu)
        QEMU_RUNNER    := qemu-aarch64-static
    else ifeq ($(ARCH),armhf)
        TARGET_TRIPLET := $(if $(IS_MUSL_TARGET),armv7l-linux-musleabihf,arm-linux-gnueabihf)
        QEMU_RUNNER    := qemu-arm-static
    else ifeq ($(ARCH),riscv64)
        # Only match Void's Bootlin sysroot layout; musl.cc on Alpine uses /usr/riscv64-linux-musl
        RISCV64_BOOTLIN_DIR := $(if $(wildcard /opt/riscv64-linux-musl-cross/riscv64-buildroot-linux-musl/sysroot),/opt/riscv64-linux-musl-cross)
        TARGET_TRIPLET      := $(strip $(if $(RISCV64_BOOTLIN_DIR),\
                                 riscv64-buildroot-linux-musl,\
                                 $(if $(IS_MUSL_TARGET),riscv64-linux-musl,riscv64-linux-gnu)))
        QEMU_RUNNER         := qemu-riscv64-static
    endif

    # Only Void's Bootlin tarball under /opt needs --sysroot; /usr/$(TARGET_TRIPLET) is built into GCC/Clang
    # (and passing --sysroot=/usr/<triplet> on Ubuntu breaks its host-prefixed libm.a linker scripts).
    # Only Void's Bootlin tarball under /opt needs --sysroot; /usr/$(TARGET_TRIPLET) is built into GCC/Clang
    # (and passing --sysroot=/usr/<triplet> on Ubuntu breaks its host-prefixed libm.a linker scripts).
    # Detect /opt/<triplet>-cross (used on Alpine via musl.cc, or Void's Bootlin tarball)
    OPT_CROSS_DIR       := $(wildcard /opt/$(TARGET_TRIPLET)-cross)
    CROSS_SYSROOT_FLAG  := $(strip $(if $(RISCV64_BOOTLIN_DIR),\
                             --sysroot=$(RISCV64_BOOTLIN_DIR)/riscv64-buildroot-linux-musl/sysroot,\
                             $(if $(OPT_CROSS_DIR),--sysroot=$(OPT_CROSS_DIR)/$(TARGET_TRIPLET))))
    CROSS_GCC_TOOLCHAIN := $(or $(RISCV64_BOOTLIN_DIR),$(OPT_CROSS_DIR),/usr)
    CROSS_CLANG_EXTRA   := $(strip $(CROSS_SYSROOT_FLAG) --gcc-toolchain=$(CROSS_GCC_TOOLCHAIN))
    CROSS_LDFLAGS       := $(strip \
                            $(if $(IS_CLANG),-fuse-ld=lld -Wno-unused-command-line-argument) \
                            -static \
                            $(if $(and $(filter alpine,$(GUEST_OS)),$(filter riscv64,$(ARCH)),$(IS_GCC)),-no-pie))

    CC  := $(strip $(if $(IS_GCC),$(TARGET_TRIPLET)-gcc,clang --target=$(TARGET_TRIPLET) $(CROSS_CLANG_EXTRA)))
    CXX := $(strip $(if $(IS_GCC),$(TARGET_TRIPLET)-g++,clang++ --target=$(TARGET_TRIPLET) $(CROSS_CLANG_EXTRA)))
    AR  := $(strip $(if $(IS_GCC),$(TARGET_TRIPLET)-ar,llvm-ar))

    QEMU_LD_PREFIX := /usr/$(if $(RISCV64_BOOTLIN_DIR),riscv64-linux-musl,$(TARGET_TRIPLET))
endif
# Export the execution runner token globally so child sub-makes can read it transitively
export QEMU_RUNNER QEMU_LD_PREFIX

# Extracts "--target=..." for Clang cross-compilation (evaluates to empty for GCC or native Clang builds)
CLANG_CROSS_TARGET_KWARG := $(wordlist 2,99,$(CXX))

# C++ Standard detection: map C++ version for CMake (2a -> 20)
CMAKE_CPP_VER := $(CPP_VER)
ifeq ($(CPP_VER),2a)
    CMAKE_CPP_VER := 20
endif

# C++ Standard detection
ifeq ($(CPP_VER),20)
# Probe compiler: does it accept -std=c++20? If exit code != 0, fallback to -std=c++2a
    COMPILER_SUPPORTS_CPP20 := $(shell $(CXX) -std=c++20 -E - < /dev/null > /dev/null 2>&1 && echo yes || echo no)
    ifeq ($(COMPILER_SUPPORTS_CPP20),yes)
        STD_CXX := -std=c++20
    else
        STD_CXX := -std=c++2a
    endif
else
    STD_CXX := -std=c++$(CPP_VER)
endif

# Match C standard versions internally to the chosen C++ specification
ifeq ($(filter 11 14,$(CPP_VER)),$(CPP_VER))
    STD_CC := -std=c11
else ifeq ($(filter 17 20 23,$(CPP_VER)),$(CPP_VER))
    # avoid c17 for now, as some compilers may not support it yet
    STD_CC := -std=c11
else
    $(error [CONFIGURATION ERROR] STD_CC not set corresponding to STD_CXX=$(STD_CXX). Check the set of valid CPP_VER in mk/config/settings.mk)
endif

# ==============================================================================
# OPTIMIZATION & DEBUG SYMBOLS
# ==============================================================================
# Debug symbols layout (-gdwarf-4 ensures Valgrind can parse Clang & GCC debug symbols without crashing)
DEBUG_SYMBOLS := -g -gdwarf-4

# Append debugging symbols in RELEASE mode whenever SANITIZER is: mem, asan, tsan
NEED_DEBUG_SYMBOLS = $(filter-out none,$(SANITIZER))

OPT_FLAGS = $(if $(filter debug,$(BUILD_TYPE)),\
                -O0 $(DEBUG_SYMBOLS),\
                -O$(OPT_LEVEL)$(if $(NEED_DEBUG_SYMBOLS), $(DEBUG_SYMBOLS)))

# ==============================================================================
# COMPILER WARNING
# ==============================================================================
# Strict warnings common to BOTH C and C++ compiler engines
WARN_COMMON     := -Wall -Wextra -Wpedantic -Wshadow -Werror -fdiagnostics-color=auto

# Pure C++ specific warnings, must not be applied to C code (they cause severe noise/crash in 3rd-party C libraries)
WARN_CXX_BASE   := -Wnon-virtual-dtor

# ------------------------------------------------------------------------------
# GRANULAR, 3rd-PARTY LIBRARY-SPECIFIC MITIGATION PATCHES PER COMPILER
# ------------------------------------------------------------------------------
ifeq ($(BUILD_SYSTEM),bazel)
    # Ignore warning noise on macro extensions due to Bazel's injection of internal system macro into its sandbox
    PATCH_CLANG_BASE := -Wno-macro-redefined -Wno-nullability-extension
else
    PATCH_CLANG_BASE :=
endif

PATCH_JSON_CLANG := $(if $(filter nlohmann_json,$(ACTIVE_3RD_LIBS)),-Wno-error=deprecated-literal-operator)
PATCH_JSON_GCC   := $(if $(filter nlohmann_json,$(ACTIVE_3RD_LIBS)),-Wno-error=dangling-reference)

PATCH_FMT_CLANG  := $(if $(filter fmt spdlog,$(ACTIVE_3RD_LIBS)),-Wno-conversion -DFMT_CONSTEVAL=)
PATCH_FMT_GCC    := $(if $(filter fmt spdlog,$(ACTIVE_3RD_LIBS)),-Wconversion)

PATCH_ALPACA_CLANG := $(if $(filter alpaca,$(ACTIVE_3RD_LIBS)),-Wno-sign-compare)

WARN_PATCH_CLANG := $(PATCH_JSON_CLANG) $(PATCH_FMT_CLANG) $(PATCH_ALPACA_CLANG) $(PATCH_CLANG_BASE)
WARN_PATCH_GCC   := $(PATCH_JSON_GCC)   $(PATCH_FMT_GCC)

# Dynamically resolve C++ warnings per active compiler
WARN_CXX_ONLY = $(WARN_CXX_BASE) $(if $(filter clang,$(COMPILER)),$(WARN_PATCH_CLANG),$(WARN_PATCH_GCC))

# ==============================================================================
# SANITIZER FLAGS
# ==============================================================================
FLAGS_ASAN_GCC   = -fsanitize=address,undefined -fno-omit-frame-pointer
FLAGS_ASAN_CLANG = -fsanitize=address,undefined -fno-omit-frame-pointer -static-libasan
FLAGS_TSAN       = -fsanitize=thread -fno-omit-frame-pointer

# Intermediate helper resolves the active AddressSanitizer block per compiler
ACTIVE_ASAN_FLAGS = $(if $(filter clang,$(COMPILER)),$(FLAGS_ASAN_CLANG),$(FLAGS_ASAN_GCC))

# Dynamic runtime selection string mapping for the core builders
SANITIZER_FLAGS = $(if $(filter asan,$(SANITIZER)),$(ACTIVE_ASAN_FLAGS),\
                  $(if $(filter tsan,$(SANITIZER)),$(FLAGS_TSAN)))

# ==============================================================================
# Overall compiler flags
# ==============================================================================
CFLAGS      = $(WARN_COMMON) $(OPT_FLAGS) $(CORTEXM_CFLAGS)
CXXFLAGS    = $(WARN_COMMON) $(WARN_CXX_ONLY) $(OPT_FLAGS) $(SANITIZER_FLAGS) $(CORTEXM_CFLAGS)
LDFLAGS     = $(SANITIZER_FLAGS) $(CORTEXM_LDFLAGS) $(CROSS_LDFLAGS)

# ==============================================================================
# PATHS TO EXPORT
# ==============================================================================
# Locate the path to CLANG's libclang_rt.asan.so
CLANG_ASAN_FILE     := $(shell find /usr/lib64/clang /usr/lib/clang -name "libclang_rt.asan.so" 2>/dev/null | head -n 1)
CLANG_SANITIZER_DIR := $(dir $(CLANG_ASAN_FILE))

# Locate the path to GCC's libasan.so
GCC_ASAN_FILE       := $(shell find /usr/lib64 /usr/lib -name "libasan.so.[0-9]" 2>/dev/null | head -n 1)
GCC_SANITIZER_DIR   := $(dir $(GCC_ASAN_FILE))

# Sanitizer paths to be exported
SHELL_ENV_CLANG = export LD_LIBRARY_PATH="$(CLANG_SANITIZER_DIR):$(LIB_DIR):$$LD_LIBRARY_PATH"
SHELL_ENV_GCC   = export LD_LIBRARY_PATH="$(GCC_SANITIZER_DIR):$(LIB_DIR):$$LD_LIBRARY_PATH"

# Intermediate injector block handles the required preloading of GCC dynamic library
GCC_PRELOAD_HOOK = $(if $(filter asan,$(SANITIZER)),$(if $(GCC_ASAN_FILE), && export LD_PRELOAD="$(GCC_ASAN_FILE)"))

# Master Shell Context Orchestrator: Combines blocks cleanly without inline comments!
EXPORT_SANITIZER_ENV = $(if $(filter clang,$(COMPILER)),\
                         $(SHELL_ENV_CLANG),\
                         $(SHELL_ENV_GCC)$(GCC_PRELOAD_HOOK))

# ==============================================================================
# VALGRIND PROFILER FLAGS
# ==============================================================================
ifeq ($(VALGRIND_TOOL),leakcheck)
    # heap leak validation profile
    VALGRIND_FLAGS := --leak-check=full \
                    --show-leak-kinds=all \
                    --track-origins=yes \
                    --error-exitcode=1 \
                    --quiet
else
    # specialized profiling for: cachegrind, callgrind, helgrind, and massif
    VALGRIND_FLAGS := --tool=$(VALGRIND_TOOL) --quiet
endif

ifeq ($(VALGRIND_TOOL),callgrind)
    VALGRIND_OUT := --callgrind-out-file=$(CURDIR)/$(ARTIFACT_SUBBASE)/callgrind.out
else ifeq ($(VALGRIND_TOOL),cachegrind)
    VALGRIND_OUT := --cachegrind-out-file=$(CURDIR)/$(ARTIFACT_SUBBASE)/cachegrind.out
else ifeq ($(VALGRIND_TOOL),massif)
    VALGRIND_OUT := --massif-out-file=$(CURDIR)/$(ARTIFACT_SUBBASE)/massif.out
else
    VALGRIND_OUT :=
endif
