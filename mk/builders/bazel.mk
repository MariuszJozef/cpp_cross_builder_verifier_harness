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

# Resolve compiler names to absolute paths, strip --target=... if present.
# whereis -b returns a clean list of real binaries, bypassing traps due to ccache symlinks!
ABS_CC  := $(word 2, $(shell whereis -b $(firstword $(CC)) 2>/dev/null))
ABS_CXX := $(word 2, $(shell whereis -b $(firstword $(CXX)) 2>/dev/null))

# Forces Clang to pull in its missing C++ sanitizer runtime linking definitions inside Bazel's graph
BAZEL_CLANG_FLAGS 			:= $(strip $(if $(filter clang,$(COMPILER)),\
								--config=clang_override --linkopt=-fsanitize-link-c++-runtime))

IS_CLANG_CROSS_COMPILER		:= $(strip $(CLANG_CROSS_TARGET_KWARG))
BAZEL_CLANG_CROSS_FLAGS   	:= $(strip $(if $(IS_CLANG_CROSS_COMPILER),\
								--copt="$(strip $(CLANG_CROSS_TARGET_KWARG))" \
								--cxxopt="$(strip $(CLANG_CROSS_TARGET_KWARG))"))
BAZEL_CLANG_CROSS_LINKOPTS	:= $(if $(IS_CLANG_CROSS_COMPILER),--linkopt="$(IS_CLANG_CROSS_COMPILER)")

IS_GCC_CROSS_COMPILER    	:= $(and $(filter gcc,$(COMPILER)),$(filter-out native cortexm,$(ARCH)))
BAZEL_GCC_CROSS_LINKOPTS 	:= $(if $(IS_GCC_CROSS_COMPILER),--linkopt="-fuse-ld=lld")

# Dynamically map each space-separated element inside SANITIZER_FLAGS directly to its own --linkopt flag token!
# This handles both GCC and Clang layouts safely without any comma tokenization quirks.
BAZEL_SAN_LINKOPTS    	:= $(foreach flag,$(strip $(SANITIZER_FLAGS)),--linkopt="$(flag)")
BAZEL_CORTEXM_LINKOPTS 	:= $(foreach flag,$(strip $(CORTEXM_LDFLAGS)),--linkopt="$(flag)")

BAZEL_BUILD_FLAGS = $(BAZEL_CMD_OPTS) \
			--repo_env=CC=$(ABS_CC) \
			--repo_env=CXX=$(ABS_CXX) \
			--repo_env=BAZEL_COMPILER=$(COMPILER) \
			--repo_env=BAZEL_CONLYOPTS="$(STD_CC)" \
			--repo_env=BAZEL_CXXOPTS="$(STD_CXX)" \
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
			$(BAZEL_GCC_CROSS_LINKOPTS) \
			$(BAZEL_SAN_LINKOPTS) \
			$(BAZEL_CORTEXM_LINKOPTS) \
			$(foreach flag,$(strip $(CXXFLAGS)),--cxxopt="$(flag)") \
			$(foreach flag,$(strip $(CFLAGS)),--copt="$(flag)")

BAZEL_RUN_FLAGS	 = $(BAZEL_BUILD_FLAGS) $(if $(QEMU_RUNNER),--run_under="$(QEMU_RUNNER)")
BAZEL_TEST_FLAGS = $(BAZEL_RUN_FLAGS) --notest_verbose_timeout_warnings

# Inherit from core build flags, swapping out the execution launcher rule
BAZEL_VALGRIND_FLAGS = $(BAZEL_BUILD_FLAGS) --run_under="$(VALGRIND) $(strip $(VALGRIND_FLAGS)) $(strip $(VALGRIND_OUT))"

# One of the possible values of SANITIZER except mem: none, asan, tsan; or instead of mem: mem_$(VALGRIND_TOOL)
BAZEL_ROOT_SUFFIX 	:= $(ENV_CTX)_$(COMPILER)_$(SANITIZER)$(if $(filter mem,$(SANITIZER)),_$(VALGRIND_TOOL))
BAZEL_STARTUP 		:= $(call bazel-startup,$(BAZEL_ROOT_SUFFIX))
# Bazel startup options must go BEFORE build/run/test
# Bazel command options must go AFTER build/run/test
# 	bazel $(BAZEL_STARTUP) build <target> $(BAZEL_CMD_OPTS)
# 	bazel $(BAZEL_STARTUP) run   <target> $(BAZEL_CMD_OPTS)
# 	bazel $(BAZEL_STARTUP) test  <target> $(BAZEL_CMD_OPTS)
.bazel-build:
	$(banner-bazel-build)
	@cd $(TARGET_DIR) && BAZEL_CC=$(ABS_CC) BAZEL_CXX=$(ABS_CXX) bazel $(BAZEL_STARTUP) build //... $(BAZEL_BUILD_FLAGS)

# Do not depend on .bazel-build because `.host-run: host-build` and `.run: build, therefore avoid double build dependence
.bazel-run:
	$(banner-bazel-run)
	@cd $(TARGET_DIR) && BAZEL_CC=$(ABS_CC) BAZEL_CXX=$(ABS_CXX) bazel $(BAZEL_STARTUP) run $(BAZEL_RUN_TARGET) $(BAZEL_RUN_FLAGS); \
	$(banner-status-sanitizer)

.bazel-unit:
	$(banner-bazel-unit)
	@cd $(TARGET_DIR) && BAZEL_CC=$(ABS_CC) BAZEL_CXX=$(ABS_CXX) bazel $(BAZEL_STARTUP) test $(BAZEL_UNIT_TARGET) $(BAZEL_TEST_FLAGS)

.bazel-integration:
	$(banner-bazel-integration)
	@cd $(TARGET_DIR) && BAZEL_CC=$(ABS_CC) BAZEL_CXX=$(ABS_CXX) bazel $(BAZEL_STARTUP) test $(BAZEL_INTEG_TARGET) $(BAZEL_TEST_FLAGS)

.bazel-test:
	$(banner-bazel-test)
	@cd $(TARGET_DIR) && BAZEL_CC=$(ABS_CC) BAZEL_CXX=$(ABS_CXX) bazel $(BAZEL_STARTUP) test $(BAZEL_TEST_TARGET) $(BAZEL_TEST_FLAGS)

# Do not depend on .bazel-build because `.host-run-memcheck: host-build` and `.run-memcheck: build`
.memcheck-bazel:
	@cd $(TARGET_DIR) && BAZEL_CC=$(ABS_CC) BAZEL_CXX=$(ABS_CXX) bazel $(BAZEL_STARTUP) run $(BAZEL_RUN_TARGET) $(BAZEL_VALGRIND_FLAGS)
