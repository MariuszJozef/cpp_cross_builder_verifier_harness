# ==============================================================================
# Bazel Dispatcher Recipes
# ==============================================================================
.PHONY: .bazel-build .bazel-run .bazel-unit .bazel-integration .bazel-test .memcheck-bazel

# Extract package path before ':target' from BAZEL_RUN_TARGET (e.g., '//src/app:main' -> '/src/app', '//:main' -> '')
BAZEL_NO_SLASHES := $(patsubst //%,%,$(BAZEL_RUN_TARGET))

ifeq ($(filter :%,$(BAZEL_NO_SLASHES)),)
    # replace ':' with a space and take the first word ('src/app:main' -> 'src/app')
    BAZEL_PKG_WORDS := $(subst :, ,$(BAZEL_NO_SLASHES))
    BAZEL_PKG_NAME  := $(firstword $(BAZEL_PKG_WORDS))
    BAZEL_PKG_DIR   := /$(BAZEL_PKG_NAME)
else
    # there is no package subfolder (e.g. it starts with ':', like ':main')
    BAZEL_PKG_DIR   :=
endif

# In container, build intermediates are isolated into /tmp; only useful artifacts are projected back to host
ifeq ($(INSIDE_CONTAINER),true)
    BIN_DIR 				:= /tmp/symlinks/bazel-bin$(BAZEL_PKG_DIR)
    LIB_DIR 				:= /tmp/symlinks/bazel-bin
    # Placed inside the transient symlinks layer so it auto-destructs on session exit!
    STAMP_FILE_GUEST_DEV	= /tmp/symlinks/bazel-bin/.stamp_guest_dev_$(FLAT_SUBDIR_TOKEN)
else
    BIN_DIR 				:= bazel-bin$(BAZEL_PKG_DIR)
    LIB_DIR 				:= bazel-bin
    STAMP_FILE_HOST      	= bazel-bin/.stamp_host_$(FLAT_SUBDIR_TOKEN)
endif

RUNTIME_LOG_DIR	= $(BIN_DIR)/main.runfiles/_main/$(ARTIFACT_CTX)

# Resolve compiler names to absolute paths, strip --target=... if present, but avoid ccache symlinks to compilers
# by stripping /usr/lib*/ccache from PATH before resolving command -v
CLEAN_PATH := $(shell echo "$$PATH" | tr ':' '\n' | grep -v '/ccache' | paste -sd ':' -)
ABS_CC     := $(shell PATH="$(CLEAN_PATH)" command -v $(firstword $(CC)) 2>/dev/null)
ABS_CXX    := $(shell PATH="$(CLEAN_PATH)" command -v $(firstword $(CXX)) 2>/dev/null)

# Forces Clang to pull in its missing C++ sanitizer runtime linking definitions inside Bazel's graph
BAZEL_CLANG_FLAGS 			:= $(strip $(if $(filter clang,$(COMPILER)),\
								--config=clang_override \
								$(if $(filter-out cortexm,$(ARCH)),\
									--linkopt=-fsanitize-link-c++-runtime)))

IS_CLANG_CROSS_COMPILER		:= $(strip $(CLANG_CROSS_TARGET_KWARG))
IS_CLANG_CORTEXM_COMPILER 	:= $(and $(filter clang,$(COMPILER)),$(filter cortexm,$(ARCH)))
IS_ANY_CLANG_CROSS        	:= $(or $(IS_CLANG_CORTEXM_COMPILER),$(strip $(IS_CLANG_CROSS_COMPILER)))
BAZEL_CLANG_CROSS_FLAGS    	:= $(foreach flag,$(strip $(CLANG_CROSS_TARGET_KWARG)),--copt="$(flag)" --cxxopt="$(flag)")
BAZEL_CLANG_CROSS_LINKOPTS 	:= $(foreach flag,$(strip $(CLANG_CROSS_TARGET_KWARG) $(CROSS_LDFLAGS)),--linkopt="$(flag)")

IS_GCC_CROSS_COMPILER    	:= $(and $(filter gcc,$(COMPILER)),$(filter-out native,$(ARCH)))
IS_GCC_CORTEXM_COMPILER 	:= $(and $(filter gcc,$(COMPILER)),$(filter cortexm,$(ARCH)))
BAZEL_GCC_CROSS_OPTS 		:= $(strip $(if $(IS_GCC_CROSS_COMPILER),\
								$(if $(CROSS_SYSROOT_FLAG),\
									--copt="$(CROSS_SYSROOT_FLAG)" \
									--cxxopt="$(CROSS_SYSROOT_FLAG)" \
									--linkopt="$(CROSS_SYSROOT_FLAG)") \
								$(if $(filter-out cortexm,$(ARCH)),--linkopt="-fuse-ld=bfd") \
								$(foreach flag,$(strip $(CROSS_LDFLAGS)),--linkopt="$(flag)")))
BAZEL_SYSROOT_OPT 			:= $(if $(IS_GCC_CROSS_COMPILER),$(CROSS_SYSROOT_FLAG))

GCC_CROSS_PREFIX := $(if $(IS_GCC_CORTEXM_COMPILER),arm-none-eabi,$(TARGET_TRIPLET))
GCC_CROSS_LD     := $(firstword $(wildcard \
                      /usr/$(GCC_CROSS_PREFIX)/bin/ld \
                      /usr/local/$(GCC_CROSS_PREFIX)/bin/ld \
                      $(if $(RISCV64_BOOTLIN_DIR),$(RISCV64_BOOTLIN_DIR)/bin/$(GCC_CROSS_PREFIX)-ld) \
                      $(shell PATH="$(CLEAN_PATH)" command -v $(GCC_CROSS_PREFIX)-ld 2>/dev/null)))

ARM_NONE_EABI_LD := $(firstword $(wildcard /usr/arm-none-eabi/bin/ld /usr/local/arm-none-eabi/bin/ld $(shell PATH="$(CLEAN_PATH)" command -v arm-none-eabi-ld 2>/dev/null)))
# Compiler wrapper/symlink setup for cross-compilation (cortexm, aarch64, armhf, riscv64) so Bazel's
# unix_cc_toolchain discovers target sysroot headers/linkers cleanly without falling back to host /usr/sbin/ld.
define ensure-clang-cross-wrapper
	$(if $(IS_CLANG_CORTEXM_COMPILER),\
		printf '#!/bin/sh\nexec $(ABS_CXX) -nostdinc -nostdinc++ $(ARM_CXX_INCLUDE) "$$@"\n' > /tmp/clang-cross && \
		chmod +x /tmp/clang-cross && ,\
	$(if $(strip $(IS_CLANG_CROSS_COMPILER)),\
		printf '#!/bin/sh\nexec $(ABS_CXX) $(CLANG_CROSS_TARGET_KWARG) "$$@"\n' > /tmp/clang-cross && \
		chmod +x /tmp/clang-cross && ,\
	$(if $(IS_GCC_CROSS_COMPILER),\
		mkdir -p /tmp/bazel-gcc-cross-bin && \
		ln -sf $(ABS_CC) /tmp/bazel-gcc-cross-bin/$(notdir $(ABS_CC)) && \
		ln -sf $(ABS_CXX) /tmp/bazel-gcc-cross-bin/$(notdir $(ABS_CXX)) && \
		ln -sf $(GCC_CROSS_LD) /tmp/bazel-gcc-cross-bin/ld && \
		ln -sf $(GCC_CROSS_LD) /tmp/bazel-gcc-cross-bin/ld.bfd && )))
endef

# BAZEL_SYSROOT_OPT 			:= $(if $(and $(IS_GCC_CROSS_COMPILER),$(CROSS_SYSROOT)),--sysroot=$(CROSS_SYSROOT))
BAZEL_CONLYOPTS_VAL 		:= $(strip $(STD_CC))$(if $(BAZEL_SYSROOT_OPT),:$(BAZEL_SYSROOT_OPT))
BAZEL_CXXOPTS_VAL   		:= $(strip $(STD_CXX))$(if $(BAZEL_SYSROOT_OPT),:$(BAZEL_SYSROOT_OPT))

# Dynamically map each space-separated element inside SANITIZER_FLAGS directly to its own --linkopt flag token!
# This handles both GCC and Clang layouts safely without any comma tokenization quirks.
BAZEL_SAN_LINKOPTS    	:= $(foreach flag,$(strip $(SANITIZER_FLAGS)),--linkopt="$(flag)")
BAZEL_CORTEXM_LINKOPTS 	:= $(foreach flag,$(strip $(CORTEXM_LDFLAGS)),--linkopt="$(flag)")

EFFECTIVE_BAZEL_CC  := $(strip $(if $(IS_GCC_CORTEXM_COMPILER),/tmp/bazel-gcc-cross-bin/$(notdir $(ABS_CXX)),\
							$(if $(IS_GCC_CROSS_COMPILER),/tmp/bazel-gcc-cross-bin/$(notdir $(ABS_CC)),\
								$(if $(IS_ANY_CLANG_CROSS),/tmp/clang-cross,$(ABS_CC)))))
EFFECTIVE_BAZEL_CXX := $(strip $(if $(IS_GCC_CROSS_COMPILER),/tmp/bazel-gcc-cross-bin/$(notdir $(ABS_CXX)),\
							$(if $(IS_ANY_CLANG_CROSS),/tmp/clang-cross,$(ABS_CXX))))

BAZEL_CXXFLAGS := $(if $(IS_CLANG_CORTEXM_COMPILER),$(filter-out -nostdinc -nostdinc++ -isystem%,$(CXXFLAGS)),$(CXXFLAGS))
BAZEL_CFLAGS   := $(if $(IS_CLANG_CORTEXM_COMPILER),$(filter-out -nostdinc -nostdinc++ -isystem%,$(CFLAGS)),$(CFLAGS))

BAZEL_BUILD_FLAGS = $(BAZEL_CMD_OPTS) \
			--repo_env=CC=$(EFFECTIVE_BAZEL_CC) \
			--repo_env=CXX=$(EFFECTIVE_BAZEL_CXX) \
			--repo_env=BAZEL_COMPILER=$(COMPILER) \
            --repo_env=BAZEL_CONLYOPTS="$(BAZEL_CONLYOPTS_VAL)" \
            --repo_env=BAZEL_CXXOPTS="$(BAZEL_CXXOPTS_VAL)" \
			--conlyopt="$(STD_CC)" \
			--cxxopt="$(STD_CXX)" \
			--host_conlyopt="$(STD_CC)" \
			--host_cxxopt="$(STD_CXX)" \
			--jobs=$(NPROCS) \
			--strip=never \
			--spawn_strategy=local \
			--watchfs=false \
			$(BAZEL_CLANG_FLAGS) \
			$(BAZEL_CLANG_CROSS_FLAGS) \
			$(BAZEL_CLANG_CROSS_LINKOPTS) \
			$(BAZEL_GCC_CROSS_OPTS) \
			$(BAZEL_SAN_LINKOPTS) \
			$(BAZEL_CORTEXM_LINKOPTS) \
			$(foreach flag,$(strip $(BAZEL_CXXFLAGS)),--cxxopt="$(flag)") \
			$(foreach flag,$(strip $(BAZEL_CFLAGS)),--copt="$(flag)")

BAZEL_RUN_FLAGS	 = $(BAZEL_BUILD_FLAGS) $(if $(QEMU_RUNNER),--run_under="$(QEMU_RUNNER)")
BAZEL_TEST_FLAGS = $(BAZEL_RUN_FLAGS) --notest_verbose_timeout_warnings

# Inherit from core build flags, swapping out the execution launcher rule
BAZEL_VALGRIND_FLAGS = $(BAZEL_BUILD_FLAGS) --run_under="$(VALGRIND) $(strip $(VALGRIND_FLAGS)) $(strip $(VALGRIND_OUT))"
BAZEL_ALPINE_FLAGS 	:= $(if $(filter alpine,$(GUEST_OS)),--server_javabase=/usr/lib/jvm/default-jvm)

# One of the possible values of SANITIZER except mem: none, asan, tsan; or instead of mem: mem_$(VALGRIND_TOOL)
BAZEL_ROOT_SUFFIX 	:= $(ENV_CTX2)_$(COMPILER)_$(SANITIZER)$(if $(filter mem,$(SANITIZER)),_$(VALGRIND_TOOL))
BAZEL_STARTUP 		:= $(call bazel-startup,$(BAZEL_ROOT_SUFFIX))
# Bazel startup options must go BEFORE build/run/test
# Bazel command options must go AFTER build/run/test
# 	bazel $(BAZEL_STARTUP) build <target> $(BAZEL_CMD_OPTS)
# 	bazel $(BAZEL_STARTUP) run   <target> $(BAZEL_CMD_OPTS)
# 	bazel $(BAZEL_STARTUP) test  <target> $(BAZEL_CMD_OPTS)
.bazel-build:
	$(banner-bazel-build)
	@cd $(CPP_PROJECT_DIR) && $(ensure-clang-cross-wrapper) \
	BAZEL_CC=$(EFFECTIVE_BAZEL_CC) BAZEL_CXX=$(EFFECTIVE_BAZEL_CXX) \
	bazel $(BAZEL_STARTUP) build //... $(BAZEL_BUILD_FLAGS)

# Do not depend on .bazel-build because `.host-run: host-build` and `.run: build, therefore avoid double build dependence
.bazel-run:
	$(banner-bazel-run)
	@cd $(CPP_PROJECT_DIR) && $(ensure-clang-cross-wrapper) \
	BAZEL_CC=$(EFFECTIVE_BAZEL_CC) BAZEL_CXX=$(EFFECTIVE_BAZEL_CXX) \
	bazel $(BAZEL_STARTUP) run $(BAZEL_RUN_TARGET) $(BAZEL_RUN_FLAGS); \
	$(banner-status-sanitizer)

.bazel-unit:
	$(banner-bazel-unit)
	@cd $(CPP_PROJECT_DIR) && $(ensure-clang-cross-wrapper) \
	BAZEL_CC=$(EFFECTIVE_BAZEL_CC) BAZEL_CXX=$(EFFECTIVE_BAZEL_CXX) \
	bazel $(BAZEL_STARTUP) test $(BAZEL_UNIT_TARGET) $(BAZEL_TEST_FLAGS)

.bazel-integration:
	$(banner-bazel-integration)
	@cd $(CPP_PROJECT_DIR) && $(ensure-clang-cross-wrapper) \
	BAZEL_CC=$(EFFECTIVE_BAZEL_CC) BAZEL_CXX=$(EFFECTIVE_BAZEL_CXX) \
	bazel $(BAZEL_STARTUP) test $(BAZEL_INTEG_TARGET) $(BAZEL_TEST_FLAGS)

.bazel-test:
	$(banner-bazel-test)
	@cd $(CPP_PROJECT_DIR) && $(ensure-clang-cross-wrapper) \
	BAZEL_CC=$(EFFECTIVE_BAZEL_CC) BAZEL_CXX=$(EFFECTIVE_BAZEL_CXX) \
	bazel $(BAZEL_STARTUP) test $(BAZEL_TEST_TARGET) $(BAZEL_TEST_FLAGS)

# Do not depend on .bazel-build because `.host-run-memcheck: host-build` and `.run-memcheck: build`
.memcheck-bazel:
	@cd $(CPP_PROJECT_DIR) && $(ensure-clang-cross-wrapper) \
	BAZEL_CC=$(EFFECTIVE_BAZEL_CC) BAZEL_CXX=$(EFFECTIVE_BAZEL_CXX) \
	bazel $(BAZEL_STARTUP) run $(BAZEL_RUN_TARGET) $(BAZEL_VALGRIND_FLAGS)
