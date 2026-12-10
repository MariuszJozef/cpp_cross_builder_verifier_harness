include mk/rules/cli_validation.mk

ifneq ($(filter guest-%,$(MAKECMDGOALS)),)
    _IS_EPHEMERAL := true
endif

MAKE_ARGS_HOST  = BUILD_SYSTEM=$(BUILD_SYSTEM) \
                    ARCH=$(ARCH) \
                    COMPILER=$(COMPILER) \
                    CPP_VER=$(CPP_VER) \
                    BUILD_TYPE=$(BUILD_TYPE) \
                    $(if $(filter release,$(BUILD_TYPE)),OPT_LEVEL=$(OPT_LEVEL)) \
                    SANITIZER=$(SANITIZER) \
                    VALGRIND_TOOL=$(VALGRIND_TOOL)

MAKE_ARGS_GUEST = $(MAKE_ARGS_HOST) \
                    GUEST_OS=$(GUEST_OS) \
                    OS_VER=$(OS_VER) \
                    _IS_EPHEMERAL=$(_IS_EPHEMERAL) \
                    _SYNOPSIS_FIRED=$(_SYNOPSIS_FIRED)

ifeq ($(ARCH),native)
    RUN_ARCH := $(shell uname -m)
else
    RUN_ARCH := $(ARCH)
endif

PLATFORM_DIR := $(BUILD_SYSTEM)_$(COMPILER)/cpp$(CPP_VER)/$(RUN_ARCH)

# Only sanitizer_asan/ and sanitizer_tsan/
# but sanitizer_mem/leakcheck/, sanitizer_mem/cachegrind/, sanitizer_mem/callgrind/, sanitizer_mem/helgrind/, sanitizer_mem/massif/
VALGRIND_TOOL_DIR   = $(if $(filter mem,$(SANITIZER)),/$(VALGRIND_TOOL))
SANITIZER_DIR       = sanitizer_$(SANITIZER)$(VALGRIND_TOOL_DIR)

PROFILE_DIR         = $(strip $(if $(filter debug,$(BUILD_TYPE)),\
                            debug/$(SANITIZER_DIR),\
                            release/O$(OPT_LEVEL)/$(SANITIZER_DIR)))

OUT_SUBDIR          = $(PLATFORM_DIR)/$(PROFILE_DIR)

# Convert subdirectory path to an underscore substring fpr stamp filenames
FLAT_SUBDIR_TOKEN   = $(subst /,_,$(OUT_SUBDIR))

ifeq ($(INSIDE_CONTAINER),true)
    # In container, build intermediates are isolated into /tmp; only useful artifacts are projected back to host
    OUT_DIR         = /tmp/build/$(CPP_PROJECT_NAME)/$(OUT_SUBDIR)

# DO NOT move Bazel variables and macro function to bazel.mk which is conditionally included only when BUILD_SYSTEM=bazel.
# BAZEL_ROOT_BASE, bazel-startup, BAZEL_CMD_OPTS are needed by clean-routine in common.mk irrespective of BUILD_SYSTEM
    BAZEL_ROOT_BASE := /tmp/bazel_repository_cache

    # $(1): one of the possible values of SANITIZER except mem: none, asan, tsan; or instead of mem: mem_$(VALGRIND_TOOL)
    bazel-startup   = \
        --output_user_root=$(BAZEL_ROOT_BASE)/root_$(1) \
        --install_base=$(BAZEL_ROOT_BASE)/install_base_$(GUEST_OS)_$(OS_VER) \
        $(if $(IS_ALPINE_OS),--server_javabase=/usr/lib/jvm/default-jvm) \
        --bazelrc=/workspace/harness/.bazelrc

    BAZEL_CMD_OPTS 	:= \
        --symlink_prefix=/tmp/symlinks/bazel- \
        --repository_cache=$(BAZEL_ROOT_BASE)/cache \
        --lockfile_mode=off

    ENV_CTX1        := $(GUEST_OS)_$(OS_VER)
    ENV_CTX2        := $(ENV_CTX1)_$(RUN_ARCH)
else
	# Ensure conditional assignment '?=' to allow terminal command-line or environment overrides
    OUT_DIR         ?= ./build/$(CPP_PROJECT_NAME)/$(OUT_SUBDIR)

# DO NOT move Bazel variables and macro function to bazel.mk which is conditionally included only when BUILD_SYSTEM=bazel.
# BAZEL_ROOT_BASE, bazel-startup, BAZEL_CMD_OPTS are needed by clean-routine in common.mk irrespective of BUILD_SYSTEM
    BAZEL_ROOT_BASE := $(HOME)/.cache/bazel/$(PROJECT_NAME)

    # $(1): one of the possible values of SANITIZER except mem: none, asan, tsan; or instead of mem: mem_$(VALGRIND_TOOL)
    bazel-startup   = \
        --output_user_root=$(BAZEL_ROOT_BASE)/root_$(1) \
        --install_base=$(BAZEL_ROOT_BASE)/install_base \
        $(if $(IS_ALPINE_OS),--server_javabase=/usr/lib/jvm/default-jvm) \
        --bazelrc=$(CURDIR)/.bazelrc

    BAZEL_CMD_OPTS  := \
        --symlink_prefix=$(CURDIR)/bazel- \
        --repository_cache=$(BAZEL_ROOT_BASE)/cache \
        --lockfile_mode=off

    ifeq ($(_IS_EPHEMERAL),true)
        ENV_CTX1    = $(GUEST_OS)_$(OS_VER)
        ENV_CTX2    = $(ENV_CTX1)_$(RUN_ARCH)
	else
        ENV_CTX1    = host
        ENV_CTX2    = $(ENV_CTX1)_$(RUN_ARCH)
	endif
endif

ARTIFACT_BASE	    := artifacts/$(CPP_PROJECT_NAME)
ARTIFACT_CTX 	    = $(ARTIFACT_BASE)/$(ENV_CTX1)
ARTIFACT_SUBBASE    = $(ARTIFACT_CTX)/$(OUT_SUBDIR)
ARTIFACT_BIN 	    = $(ARTIFACT_SUBBASE)/bin
ARTIFACT_LIB 	    = $(ARTIFACT_SUBBASE)/lib
ARTIFACT_TXT 	    = $(ARTIFACT_CTX)/txt
ARTIFACT_JSON	    = $(ARTIFACT_CTX)/json
# ARTIFACT_CSV	    =

# ------------------------------------------------------------------------------
# N.B.
# If you add here e.g. ARTIFACT_CSV be sure to augment the body of define copy-runtime-artifacts in mk/rules/common.mk
# following a similar pattern therein
# ------------------------------------------------------------------------------
ARTIFACT_RUN 	    = $(ARTIFACT_TXT) $(ARTIFACT_JSON)

# Dynamically export to ALL downstream shell processes invoked by Make on the host
export ARTIFACT_DIR = $(ARTIFACT_CTX)

# Provide a helper list exclusively for Make directory-creation targets
ARTIFACT_DIRS_TO_CREATE = \
    $(ARTIFACT_BIN) \
    $(ARTIFACT_LIB) \
    $(ARTIFACT_RUN)

# Synchronise compilation parameters via a global stamp file; recompile whenever a compilation parameter changes
STAMP_FILE_GUEST_PROD       = $(ARTIFACT_BIN)/../.stamp_guest_prod_cpp$(CPP_VER)_$(SANITIZER)
STAMP_FILE_GUEST_EPHEMERAL  = $(ARTIFACT_BIN)/../.stamp_guest_ephemeral_cpp$(CPP_VER)_$(SANITIZER)

# Compilation parameters for CMake and Make; for Bazel see bazel.mk
ifneq ($(BUILD_SYSTEM),bazel)
    ifeq ($(INSIDE_CONTAINER),true)
        STAMP_FILE_GUEST_DEV    = $(OUT_DIR)/.stamp_guest_dev_cpp$(CPP_VER)_$(SANITIZER)
        THIRDPARTY_SRC          := /tmp/cmake_3rdparty_cache
    else
        STAMP_FILE_HOST         = $(OUT_DIR)/.stamp_host_cpp$(CPP_VER)_$(SANITIZER)
        THIRDPARTY_SRC          := external
    endif
endif

ARTIFACT_SUBDIRS                := $(wildcard $(ARTIFACT_BASE)/*)
ARTIFACT_GUEST_DIRS_TO_PURGE    := $(filter-out $(ARTIFACT_BASE)/host_% $(ARTIFACT_BASE)/.gitkeep,$(ARTIFACT_SUBDIRS))

# True if inside a container (shell-dev) AND the 'clean*' modifier 'guest-all' was explicitly typed
WIPE_ALL_ARTIFACT_GUESTS_FROM_WITHIN_CONTAINER  = $(strip $(and $(filter true,$(INSIDE_CONTAINER)),\
                                                            $(filter guest-all,$(MAKECMDGOALS))))
# True if running on host AND the 'clean*' modifier 'guest-all' was explicitly typed
WIPE_ALL_ARTIFACT_GUESTS_FROM_WITHIN_HOST       = $(strip $(if $(filter true,$(INSIDE_CONTAINER)),,\
                                                            $(filter guest-all,$(MAKECMDGOALS))))
