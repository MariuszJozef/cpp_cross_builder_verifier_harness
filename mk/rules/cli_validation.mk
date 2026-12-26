# ==============================================================================
# Prohibit manual SANITIZER=... and ARCH=... overrides by user on CLI
# (Allowed only in internal sub-make invocations after .synopsis sets _SYNOPSIS_FIRED)
# ==============================================================================
ifeq ($(_SYNOPSIS_FIRED),)
    ifeq ($(origin SANITIZER),command line)
        $(warning *** [CLI WARNING] Direct 'SANITIZER=$(SANITIZER)' CLI override is prohibited.)
        $(warning *** [CLI WARNING] Use dedicated targets instead (e.g., 'host-run-asan', 'guest-run-tsan', 'run-memcheck').)
        $(error [CLI ERROR] Terminating due to prohibited SANITIZER override)
    endif

    ifeq ($(origin ARCH),command line)
        $(warning *** [CLI WARNING] Direct 'ARCH=$(ARCH)' CLI override is prohibited.)
        $(warning *** [CLI WARNING] Use explicit architecture targets instead (e.g., 'guest-build-aarch64', 'guest-run-dev-riscv64', 'build-cortexm').)
        $(error [CLI ERROR] Terminating due to prohibited ARCH override)
    endif
endif

# DO NOT move this block ahead of `ifeq ($(origin SANITIZER),command line)` above, as 'origin' would no longer be 'command line' but 'override'!
SANITIZER           := none
override SANITIZER  := $(shell echo "$(SANITIZER)" | tr '[:upper:]' '[:lower:]')

# The only available SANITIZER modes are: none, mem, asan, tsan
# This validation catches misspelled SANITIZER value when set internally
ifeq ($(filter none mem asan tsan,$(SANITIZER)),)
    $(warning *** [CLI WARNING] Malformed or unsupported internal SANITIZER compilation mode: '$(SANITIZER)'.)
    $(error [CLI ERROR] Expected [none, mem, asan, tsan])
endif

# ==============================================================================
# Debug -O0 is the only allowed optimization level; warn if user overrides it on CLI and reset it to 0
# ==============================================================================
define warn-debug-opt-kwarg-mismatch
    $(warning [CLI WARNING] Conflicting CLI parameter mismatch! BUILD_TYPE is '$(1)', but OPT_LEVEL=$(2) was passed.)
    $(warning [CLI WARNING] Debug builds strictly enforce optimization -O0; resetting to OPT_LEVEL=0.)
endef

ifeq ($(BUILD_TYPE),debug)
    # If the user explicitly overwrites OPT_LEVEL via the command line with anything other than 0
    # 'command line' prevents the default OPT_LEVEL ?= 2 from triggering
    ifeq ($(origin OPT_LEVEL),command line)
        ifneq ($(strip $(OPT_LEVEL)),0)
            # The warning fires exactly once at the entry node, and remains silent downstream!
            ifeq ($(_WARN_FIRED),)
                $(call warn-debug-opt-kwarg-mismatch,$(BUILD_TYPE),$(OPT_LEVEL))
                _WARN_FIRED := true
                export _WARN_FIRED
            endif
            override OPT_LEVEL := 0
        endif
    endif
endif

# ==============================================================================
# In interactive container (shell-dev) the two modifiers 'host' and 'guest' of 'clean*' targets have no effect:
#     make -f Makefile.guest clean host
#     make -f Makefile.guest clean guest
#
# and are equivalent to
#     make -f Makefile.guest clean
# ==============================================================================
ifeq ($(INSIDE_CONTAINER),true)
    ifneq ($(filter clean clean-deps clean-expunge clean-expunge-deps,$(MAKECMDGOALS)),)
        ifneq ($(filter host guest,$(MAKECMDGOALS)),)
            $(warning [CLI WARNING] Ignoring modifier '$(filter host guest,$(MAKECMDGOALS))'; it has no effect inside a container.)
            $(warning [CLI WARNING] Cleaning active container context without '$(filter host guest,$(MAKECMDGOALS))'.)
        endif
    endif
endif

CROSS_ARCHES        := aarch64 armhf riscv64 cortexm
QEMU_CROSS_ARCHES	:= aarch64 armhf riscv64
ALLOWED_ARCHES      ?= native $(CROSS_ARCHES)

# Resolve effective target architecture from MAKECMDGOALS (for pre-execution CLI validation)
# Loop a over CROSS_ARCHES; when e.g. MAKECMDGOALS is build-riscv64, filter matches %-$(a) for a = riscv64 --> ARCH
_GOAL_ARCH := $(strip $(foreach a,$(CROSS_ARCHES),$(if $(filter %-$(a),$(MAKECMDGOALS)),$(a))))
ifneq ($(_GOAL_ARCH),)
    override ARCH := $(_GOAL_ARCH)
endif

# Block user-space Linux cross-architectures on distros lacking target Linux sysroots (glibc or musl)
ifneq ($(filter $(QEMU_CROSS_ARCHES),$(ARCH)),)
    ifneq ($(filter fedora arch,$(GUEST_OS)),)
        $(warning *** [CLI WARNING] Architecture '$(ARCH)' requires a user-space Linux glibc/libstdc++/musl cross-sysroot.)
        $(warning *** [CLI WARNING] Available GUEST_OS that build '$(ARCH)' are: Ubuntu, Void (OS_VER=musl|glibc))
        $(warning *** [CLI WARNING] GUEST_OS='$(GUEST_OS)' only supports native x86_64 and bare-metal 'cortexm' (arm-none-eabi).)
        $(error [CLI ERROR] Unsupported target architecture '$(ARCH)' for GUEST_OS='$(GUEST_OS)'. Use GUEST_OS=ubuntu or GUEST_OS=void.)
    endif
endif

# Block runtime, test, sanitizer, and valgrind goals on bare-metal cortexm
ifeq ($(ARCH),cortexm)
    ifneq ($(filter %run% %test% %unit% %integration% %asan% %tsan% %memcheck%,$(MAKECMDGOALS)),)
        $(warning *** [CLI WARNING] Bare-metal 'cortexm' (arm-none-eabi) has no OS kernel or POSIX runtime.)
        $(error [CLI ERROR] Runtime/test targets are unsupported for 'cortexm'. Only build targets ('guest-build-cortexm', 'build-cortexm') are allowed.)
    endif
endif

NON_UTILITY_GOALS := $(filter-out help clean% symlink-project bootstrap,$(MAKECMDGOALS))
# This should trigger only when buildable goals are requested, but let through all utility goals.
ifneq ($(NON_UTILITY_GOALS),)
    # Enforce per-project architecture restrictions (if ALLOWED_ARCHES is set in .harness.mk)
    ifeq ($(filter $(ARCH),$(ALLOWED_ARCHES)),)
        $(warning *** [CLI WARNING] Project '$(notdir $(CPP_PROJECT_DIR))' only supports ARCH=[$(ALLOWED_ARCHES)], got ARCH='$(ARCH)'.)
        $(warning *** [CLI WARNING] Try e.g. 'guest-build-$(firstword $(ALLOWED_ARCHES))'.)
        $(error [CLI ERROR] Unsupported architecture '$(ARCH)' for this project)
    endif
endif

# Targets that require an active C++ target project in CPP_PROJECT_DIR
TARGETS_NEED_CPP_PROJECT := \
    host-% guest-% shell-dev build run unit integration test \
    cppcheck% %memcheck% %asan %tsan verify%

ifneq ($(filter $(TARGETS_NEED_CPP_PROJECT),$(MAKECMDGOALS)),)
    # Exclude the clean modifiers 'guest', 'guest-all' and guest-ccache-* which does ccache inspect/clear
    ifeq ($(filter guest guest-all guest-ccache-%,$(MAKECMDGOALS)),)
        ifeq ($(strip $(CPP_PROJECT_DIR)),)
            $(warning *** [CLI WARNING] Select a target project to build, run, or verify:)
            $(warning *** [CLI WARNING]     ln -sfn /path/to/project ./project_under_harness)
            $(warning *** [CLI WARNING] or pass CPP_PROJECT_DIR=/path/to/project on CLI)
            $(error [CLI ERROR] CPP_PROJECT_DIR is not resolved)
        endif
        ifeq ($(wildcard $(CPP_PROJECT_DIR)/.),)
            $(error [CLI ERROR] CPP_PROJECT_DIR='$(CPP_PROJECT_DIR)' does not exist or is a broken symlink)
        endif
    endif
endif

TARGETS_NEED_BUILD_FILES := \
    host-build host-run host-unit host-integration host-test \
    guest-build% guest-run% guest-unit% guest-integration% guest-test% \
    build% run% unit% integration% test% %memcheck% %asan %tsan

# $(1): $(BUILD_SYSTEM)
# $(2): $(CPP_PROJECT_DIR)
# $(3): the missing build script(s), i.e. 'CMakeLists.txt', 'MODULE.bazel' and/or BUILD.bazel
define assert-missing-build-script
    $(warning *** [CLI WARNING] Selected BUILD_SYSTEM=$(1) and)
    $(warning *** [CLI WARNING] CPP_PROJECT_DIR=$(call relativize-tildeify,$(2)))
    $(warning *** [CLI WARNING] but $(3) does not exist in CPP_PROJECT_DIR!)
    $(error [CLI ERROR] Missing build script(s) in CPP_PROJECT_DIR)
endef

ifneq ($(filter $(TARGETS_NEED_BUILD_FILES),$(MAKECMDGOALS)),)
    ifeq ($(BUILD_SYSTEM),cmake)
        ifeq ($(wildcard $(CPP_PROJECT_DIR)/CMakeLists.txt),)
            $(call assert-missing-build-script,$(BUILD_SYSTEM),$(CPP_PROJECT_DIR),CMakeLists.txt)
        endif
    else ifeq ($(BUILD_SYSTEM),bazel)
        ifeq ($(wildcard $(CPP_PROJECT_DIR)/MODULE.bazel $(CPP_PROJECT_DIR)/BUILD.bazel),)
            $(call assert-missing-build-script,$(BUILD_SYSTEM),$(CPP_PROJECT_DIR),MODULE.bazel nor BUILD.bazel)
        endif
        ifeq ($(wildcard $(CPP_PROJECT_DIR)/MODULE.bazel),)
            $(call assert-missing-build-script,$(BUILD_SYSTEM),$(CPP_PROJECT_DIR),MODULE.bazel)
        endif
        ifeq ($(wildcard $(CPP_PROJECT_DIR)/BUILD.bazel),)
            $(call assert-missing-build-script,$(BUILD_SYSTEM),$(CPP_PROJECT_DIR),BUILD.bazel)
        endif
    endif
endif
