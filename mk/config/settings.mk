# ~~~ User-Editable Defaults ~~~
# ==============================================================================
# Primary Toolchain & Standard Configuration
# Ensure conditional assignment '?=' to allow terminal command-line or environment overrides.
# See validations at the bottom of this file for allowed/disallowed values!
# ==============================================================================
BUILD_SYSTEM        ?= cmake
COMPILER            ?= gcc
CPP_VER             ?= 20
ARCH                ?= native
BUILD_TYPE          ?= Debug
OPT_LEVEL           ?= 2
GUEST_OS		    ?= ubuntu
OS_VER              ?= 24.04
MISRA               ?= false
CPPCHECK            ?= cppcheck
VALGRIND            ?= valgrind
VERIFY_LOG_DIR      ?= logs

# Number of CPU cores to leave completely idle for host system responsiveness during heavy matrix compilations
SPARE_PROCS         ?= 5
# Force single-threaded execution (NPROCS = 1) for trace debugging. (See calculation in mk/rules/common.mk)
FORCE_NPROCS_EQ_1   ?= false

# Resolve external C++ target directory:
# - Inside container: mounted at /workspace/target
# - On host: CLI override TARGET_DIR=..., or symlink ./source, or parent dir (submodule mode)
ifeq ($(INSIDE_CONTAINER),true)
    TARGET_DIR ?= /workspace/target
else
    ifeq ($(origin TARGET_DIR),undefined)
        ifneq ($(wildcard $(CURDIR)/source),)
            TARGET_DIR := $(realpath $(CURDIR)/source)
        else ifneq ($(wildcard $(CURDIR)/../CMakeLists.txt $(CURDIR)/../MODULE.bazel $(CURDIR)/../BUILD.bazel),)
            TARGET_DIR := $(abspath $(CURDIR)/..)
        endif
    else
        override TARGET_DIR := $(realpath $(TARGET_DIR))
    endif
endif

# ==============================================================================
# Image, container, and compose service names for docker-compose.yaml
# ==============================================================================
# Query the Dockerfile.$(GUEST_OS) that Docker/Podman is about to compile;
# if the string 'AS heavy-builder-with-cross-compilers' exists, it evaluates to 'qemu', otherwise 'noqemu'.
# The latter builds drastically smaller images (400 MB vs 3.3 GB) but without cross-compilation support nor QEMU
IS_QEMU         := $(shell grep -q "AS heavy-builder-with-cross-compilers" docker/Dockerfile.$(GUEST_OS) 2>/dev/null && \
                    echo qemu || echo noqemu)
TARGET_STAGE    := $(if $(filter qemu,$(IS_QEMU)),heavy-builder-with-cross-compilers,light-builder-without-cross-compilers)
PROJECT_NAME    := $(notdir $(patsubst %/,%,$(CURDIR)))

# Conditional (lazy) assignment is necessary here to allow (tests/meta/test_orchestrator.py)
#     def test_image_nuke_all_removes_dummy_project_containers_and_images()
# to override PROJECT_NICK so as not to nuke all of the images intended for real work!
PROJECT_NICK    ?= cpp_verifier_harness

# Map image capability label accurately per branch and OS toolchain support
ifeq ($(IS_QEMU),qemu)
    BUILDER_ROLE := $(if $(filter ubuntu void,$(GUEST_OS)),cross_builder,native_baremetal_builder)
else
    BUILDER_ROLE := native_builder
endif

IMAGE_BUILDER       := $(PROJECT_NICK)_dev_$(BUILDER_ROLE)_$(GUEST_OS):$(OS_VER)
IMAGE_RUNTIME       := $(PROJECT_NICK)_prod_$(GUEST_OS):$(OS_VER)
CONTAINER_BUILDER   := $(PROJECT_NICK)_dev_$(BUILDER_ROLE)_$(GUEST_OS)_$(OS_VER)
CONTAINER_RUNTIME   := $(PROJECT_NICK)_prod_$(GUEST_OS)_$(OS_VER)
SERVICE_BUILDER     := cpp-builder
SERVICE_RUNTIME     := cpp-runtime

# ==============================================================================
# CMAKE builder specific - adjust as needed
# Ensure conditional assignment '?=' to allow terminal command-line or environment overrides.
# ==============================================================================
CMAKE_GENERATOR     ?= "Unix Makefiles"

# Choose an output engine for CMake tests: CTest (standard suite layout), GTest (verbose print grid)
CTEST_NOT_GTEST     ?= true

# ==============================================================================
# FORCE lowercase on terminal command-line inputs so user can type e.g. BUILD_SYSTEM=cMakE
# ==============================================================================
override BUILD_SYSTEM       := $(shell echo "$(BUILD_SYSTEM)" | tr '[:upper:]' '[:lower:]')
override COMPILER           := $(shell echo "$(COMPILER)" | tr '[:upper:]' '[:lower:]')
override BUILD_TYPE         := $(shell echo "$(BUILD_TYPE)" | tr '[:upper:]' '[:lower:]')
override ARCH               := $(shell echo "$(ARCH)" | tr '[:upper:]' '[:lower:]')
override GUEST_OS           := $(shell echo "$(GUEST_OS)" | tr '[:upper:]' '[:lower:]')
override MISRA              := $(shell echo "$(MISRA)" | tr '[:upper:]' '[:lower:]')
override FORCE_NPROCS_EQ_1  := $(shell echo "$(FORCE_NPROCS_EQ_1)" | tr '[:upper:]' '[:lower:]')
override CTEST_NOT_GTEST    := $(shell echo "$(CTEST_NOT_GTEST)" | tr '[:upper:]' '[:lower:]')
override VERIFY_LOG_DIR     := $(shell echo "$(VERIFY_LOG_DIR)" | tr '[:upper:]' '[:lower:]')

# Do not enforce lowercase for CPPCHECK nor VALGRIND;
# if either is installed in a non-standard location, user can supply their (case-specific) path on CLI, e.g.:
#     VALGRIND=/opt/Valgrind/bin/valgrind
#     CPPCHECK=/opt/CppCheck/bin/cppcheck

# ==============================================================================
# Enforce Bounds Constraints on Configuration Variables
# ==============================================================================
ifeq ($(filter cmake bazel,$(BUILD_SYSTEM)),)
    $(error [CONFIGURATION ERROR] Unsupported BUILD_SYSTEM '$(BUILD_SYSTEM)'. Expected [cmake, bazel])
endif

ifeq ($(filter gcc clang,$(COMPILER)),)
    $(error [CONFIGURATION ERROR] Unsupported COMPILER '$(COMPILER)'. Expected [gcc, clang])
endif

ifeq ($(filter 11 14 17 20 23,$(CPP_VER)),)
    $(error [CONFIGURATION ERROR] Unsupported CPP_VER '$(CPP_VER)'. Expected [11, 14, 17, 20, 23])
endif

ifeq ($(filter native aarch64 armhf cortexm riscv64,$(ARCH)),)
    $(error [CONFIGURATION ERROR] Unsupported ARCH '$(ARCH)'. Expected [native, aarch64, armhf, cortexm, riscv64])
endif

ifeq ($(filter debug release,$(BUILD_TYPE)),)
    $(error [CONFIGURATION ERROR] Unsupported BUILD_TYPE '$(BUILD_TYPE)'. Expected [debug, release])
endif

ifeq ($(filter 0 1 2 3 s g,$(strip $(OPT_LEVEL))),)
    $(error [CONFIGURATION ERROR] Unsupported OPT_LEVEL '$(OPT_LEVEL)'. Expected standard compiler flags: [0, 1, 2, 3, s, g])
endif

ifeq ($(filter true false,$(MISRA)),)
    $(error [CONFIGURATION ERROR] Invalid MISRA flag value '$(MISRA)'. Expected [true, false])
endif

# Validate that SPARE_PROCS is a pure non-negative base-10 integer
ifeq ($(shell echo "$(strip $(SPARE_PROCS))" | grep -E '^[0-9]+$$' >/dev/null && echo "ok"),)
    $(error [CONFIGURATION ERROR] Invalid SPARE_PROCS value '$(SPARE_PROCS)'. Expected a positive integer or 0)
endif

ifeq ($(filter true false,$(FORCE_NPROCS_EQ_1)),)
    $(error [CONFIGURATION ERROR] Invalid FORCE_NPROCS_EQ_1 flag value '$(FORCE_NPROCS_EQ_1)'. Expected [true, false])
endif

ifeq ($(filter true false,$(CTEST_NOT_GTEST)),)
    $(error [CONFIGURATION ERROR] Invalid CTEST_NOT_GTEST flag value '$(CTEST_NOT_GTEST)'. Expected [true, false])
endif

# ==============================================================================
# Validate OS_VER for chosen GUEST_OS
# ==============================================================================
ifeq ($(GUEST_OS),fedora)
    VALID_VER := $(filter $(OS_VER), 42 43 44)
    ifeq ($(VALID_VER),)
        $(error [CONFIGURATION ERROR] Unsupported OS_VER '$(OS_VER)' for Fedora. Expected point releases: [42, 43, 44])
    endif
    BASE_IMAGE := fedora:$(OS_VER)
else ifeq ($(GUEST_OS),ubuntu)
    VALID_VER := $(filter $(OS_VER), 22.04 24.04 26.04)
    ifeq ($(VALID_VER),)
        $(error [CONFIGURATION ERROR] Unsupported OS_VER '$(OS_VER)' for Ubuntu. Expected LTS point releases: [22.04, 24.04, 26.04])
    endif
    BASE_IMAGE := ubuntu:$(OS_VER)
else ifeq ($(GUEST_OS),arch)
    # Rolling release layout uses 'latest' exclusively as its tracking version tag
    ifeq ($(filter latest,$(OS_VER)),)
        $(error [CONFIGURATION ERROR] Invalid OS_VER '$(OS_VER)' for rolling-release Arch Linux. Expected: 'latest')
    endif
    BASE_IMAGE := archlinux:latest
else ifeq ($(GUEST_OS),void)
    ifeq ($(filter glibc musl,$(OS_VER)),)
        $(error [CONFIGURATION ERROR] Invalid OS_VER '$(OS_VER)' for Void Linux. Expected: 'glibc' or 'musl')
    endif
    ifeq ($(OS_VER),musl)
        BASE_IMAGE := voidlinux/voidlinux-musl:latest
    else
        BASE_IMAGE := voidlinux/voidlinux:latest
    endif
else ifeq ($(GUEST_OS),alpine)
    VALID_VER := $(filter $(OS_VER), 3.20 3.21 latest)
    ifeq ($(VALID_VER),)
        $(error [CONFIGURATION ERROR] Unsupported OS_VER '$(OS_VER)' for Alpine Linux. Expected: [3.20, 3.21, latest])
    endif
    BASE_IMAGE := alpine:$(OS_VER)
else
    $(error [CONFIGURATION ERROR] Unsupported GUEST_OS '$(GUEST_OS)'. Supported target systems are: 'fedora', 'ubuntu', 'arch', or 'void')
endif

# Export these variables directly into the shell environment memory table.
export TARGET_DIR IMAGE_BUILDER IMAGE_RUNTIME CONTAINER_BUILDER CONTAINER_RUNTIME BASE_IMAGE TARGET_STAGE

CROSS_ARCHES            := aarch64 armhf riscv64 cortexm
USERSPACE_CROSS_ARCHES  := aarch64 armhf riscv64
