# Do not display private variables which users shouldn't copy-paste to CLI
_PUBLIC_MAKE_ARGS_HOST  = $(filter-out _% ARCH=% SANITIZER=% VALGRIND_TOOL=%,$(MAKE_ARGS_HOST))
_PUBLIC_MAKE_ARGS_GUEST = $(filter-out _% ARCH=% SANITIZER=% VALGRIND_TOOL=%,$(MAKE_ARGS_GUEST))
_PUBLIC_CONTAINER_ARGS 	:= $(IMAGE_ARGS) $(_PUBLIC_MAKE_ARGS_HOST)

IS_GUEST_PROD_GOAL          := $(filter guest-run-prod,$(MAKECMDGOALS))
IS_GUEST_DEV_GOAL           := $(filter guest-%,$(MAKECMDGOALS))
IS_GUEST_INTERACTIVE_GOAL   := $(filter build run run-memcheck run-asan run-tsan unit integration test,$(MAKECMDGOALS))

TEXT_GUEST_INTERACTIVE_DEV  := GUEST DEV (interactive container: GUEST_OS=$(GUEST_OS), OS_VER=$(OS_VER))
TEXT_GUEST_EPHEMERAL_DEV    := GUEST DEV (ephemeral container: GUEST_OS=$(GUEST_OS), OS_VER=$(OS_VER))
TEXT_GUEST_EPHEMERAL_PROD   := GUEST PROD (ephemeral container: GUEST_OS=$(GUEST_OS), OS_VER=$(OS_VER))

# If executing inside a container, check if it is an automated headless pass or interactive shell-dev
GUEST_LANDSCAPE = $(if $(filter true,$(_IS_EPHEMERAL)),\
                    $(TEXT_GUEST_EPHEMERAL_DEV),\
                    $(TEXT_GUEST_INTERACTIVE_DEV))

HOST_LANDSCAPE  = $(if $(IS_GUEST_PROD_GOAL),\
                    $(TEXT_GUEST_EPHEMERAL_PROD),\
                    $(if $(IS_GUEST_DEV_GOAL),$(TEXT_GUEST_EPHEMERAL_DEV),HOST))

EXECUTION_LANDSCAPE = $(strip $(if $(filter true,$(INSIDE_CONTAINER)),\
                                $(GUEST_LANDSCAPE),\
                                $(HOST_LANDSCAPE)))

IS_ASAN  	= $(filter asan,$(SANITIZER))
IS_TSAN   	= $(filter tsan,$(SANITIZER))
IS_VALGRIND	= $(filter mem,$(SANITIZER))

SANITIZER_DISPLAY_STATUS = $(strip \
    $(if $(IS_ASAN),ASan [$(strip $(SANITIZER_FLAGS))],\
    $(if $(IS_TSAN),TSan [$(strip $(SANITIZER_FLAGS))],\
    $(if $(IS_VALGRIND),Valgrind [none],none))))

SYNOPSIS_BUILD_SYSTEM = $(subst cmake,CMAKE,$(subst bazel,BAZEL,$(BUILD_SYSTEM)))
SYNOPSIS_GOALS        = $(or $(MAKECMDGOALS),$(.DEFAULT_GOAL))
# SYNOPSIS_TRIPLET      := $(or $(TARGET_TRIPLET),$(shell $(firstword $(CXX)) -dumpmachine 2>/dev/null))

SYNOPSIS_CXX = $(strip $(notdir $(firstword $(CXX))) $(filter --target=%,$(CXX)))

define banner-synopsis
    echo "================================================================="; \
    echo "Project Under Harness:        $(call relativize-tildeify,$(CPP_PROJECT_DIR))"; \
    echo "Execute Context:              $(EXECUTION_LANDSCAPE)"; \
    echo "Build System & Goal(s):       $(SYNOPSIS_BUILD_SYSTEM) & $(SYNOPSIS_GOALS)"; \
    echo "Architecture & Toolchain:     $(RUN_ARCH) & $(SYNOPSIS_CXX) C++$(CPP_VER)"; \
    echo "Optimisation:                 $(BUILD_TYPE) $(strip $(OPT_FLAGS))"; \
    echo "Active Sanitizer Flags:       $(SANITIZER_DISPLAY_STATUS)"; \
    echo "================================================================="
endef
# define banner-synopsis
#     echo "================================================================="; \
#     echo "Build & Execute Context:      $(EXECUTION_LANDSCAPE)"; \
#     echo "Build System & Goal(s):       $(SYNOPSIS_BUILD_SYSTEM) $(SYNOPSIS_GOALS)"; \
#     echo "Architecture:                 $(RUN_ARCH) ($(SYNOPSIS_TRIPLET))"; \
#     echo "Toolchain:                    $(notdir $(firstword $(CXX))) C++$(CPP_VER) $(BUILD_TYPE)"; \
#     echo "Optimisation Level:           $(strip $(OPT_FLAGS))"; \
#     echo "Warnings (C & C++):           $(strip $(WARN_COMMON))"; \
#     echo "Warnings (C++ Only):          $(strip $(WARN_CXX_ONLY))"; \
#     echo "Active Sanitizer Flags:       $(SANITIZER_DISPLAY_STATUS)"; \
#     echo "Project Under Harness:        $(call relativize-tildeify,$(CPP_PROJECT_DIR))"; \
#     echo "================================================================="
# endef

TARGETS_HOT_RUN := \
    host-run host-unit host-integration host-test \
    run unit integration test

define banner-hot-run-separator
	$(if $(filter true,$(_IS_EPHEMERAL)),true,\
		$(if $(filter $(TARGETS_HOT_RUN),$(MAKECMDGOALS)),\
			$(if $(filter none,$(SANITIZER)),\
				echo "",true),true))
endef

# $(1): Text string label to frame as a major action header
define banner-line1
    echo "-----------------------------------------------------------------"; \
    echo ">>> $(1)"; \
    echo "-----------------------------------------------------------------"
endef

# $(1): Text string label to frame as a minor action sub-header
define banner-line2
    echo "================================================================="; \
    echo "==> $(1)"; \
    echo "================================================================="
endef

# DO NOT REMOVE THE TWO EMPTY LINES INSIDE THIS MACRO! Required for carriage-return linebreaks in text substitutions.
define newline


endef

# --- Container Image Generation ---
TEXT_IMAGE_BUILD := Images: GUEST_OS=$(GUEST_OS), OS_VER=$(OS_VER), PROJECT_NICK=$(PROJECT_NICK), BUILDER_ROLE=$(BUILDER_ROLE)

# $(1): Optional modifier command-line flags passed straight to Compose (e.g., "--no-cache")
define banner-image-build
    @echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    @echo "$(if $(strip $(1)),Rebuilding,Building) $(TEXT_IMAGE_BUILD)"
    @echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    @echo "$(subst $(subst ,, ), \\$(newline),$(strip $(IMAGE_ARGS))) \\"
    @echo "$(COMPOSE_CMD) -f docker/docker-compose.yml build $(1)"
    @echo ""
endef

define banner-image-nuke
    @echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    @echo "Purging Project Image: $(TEXT_IMAGE_BUILD)"
    @echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    @echo "$(subst $(subst ,, ), \\$(newline),$(strip $(IMAGE_ARGS))) \\"
    @echo "$(COMPOSE_CMD) -f docker/docker-compose.yml down --volumes --remove-orphans"
    @echo "$(CONTAINER_ENGINE) rmi $(IMAGE_BUILDER) $(IMAGE_RUNTIME)"
    @echo ""
endef

define banner-image-nuke-all-compose-purge
    echo ">>> Destructive Sandbox Volume Purge"; \
    echo "$(subst $(subst ,, ), \\$(newline),$(strip $(IMAGE_ARGS))) \\"; \
    echo "$(COMPOSE_CMD) -f docker/docker-compose.yml down --volumes --remove-orphans"; \
    echo ""
endef

define banner-compose-down
    @echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    @echo "Terminating Project Orchestration Lifecycle States (All Guest OSes)"
    @echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    @echo "$(subst $(subst ,, ), \\$(newline),$(strip $(IMAGE_ARGS))) \\"
    @echo "$(COMPOSE_CMD) -f docker/docker-compose.yml down --remove-orphans"
    @echo ""
endef

define banner-compose-purge
    @echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    @echo "WARNING: Executing Destructive Sandbox Volume Purge (All Guest OSes)"
    @echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    @echo "$(subst $(subst ,, ), \\$(newline),$(strip $(IMAGE_ARGS))) \\"
    @echo "$(COMPOSE_CMD) -f docker/docker-compose.yml down --volumes --remove-orphans"
endef

define banner-host-build
    @echo "make -f Makefile.host host-build \\"
    @echo "        $(subst $(subst ,, ), \\$(newline)        ,$(strip $(_PUBLIC_MAKE_ARGS_HOST)))"
endef

# 	@$(banner-hot-separator-stamp-file-host)
define banner-host-run
	@echo "make -f Makefile.host host-run \\"
	@echo "        $(subst $(subst ,, ), \\$(newline)        ,$(strip $(_PUBLIC_MAKE_ARGS_HOST)))"
endef

define banner-cmake-configure
    @echo "-----------------------------------------------------------------"
    @echo ">>> CMake Configure"
    @echo "-----------------------------------------------------------------"
endef

define banner-cmake-build
    @echo "-----------------------------------------------------------------"
    @echo ">>> CMake Compile & Link"
    @echo "-----------------------------------------------------------------"
endef

define banner-cmake-run
    @echo "-----------------------------------------------------------------"
    @echo ">>> CMake Run Target"
    @echo "-----------------------------------------------------------------"
    @echo $(QEMU_RUNNER) $(BIN_APP_PATH)
endef

# ==============================================================================
# Bazel Flag Unpacker
# ==============================================================================
# $(1): Target action keyword verb (e.g., "build", "run", "test")
# $(2): Target execution goal path label (e.g., "//...", "$(BAZEL_RUN_TARGET)")
# $(3): Specific flags array variable to expand vertically (e.g., "$(BAZEL_FLAGS)")
# $(4): Optional boolean flag to append Valgrind flags (true/false)
# Let sed trim the trailing backslash off a last line
define banner-bazel-action
	RAW_STARTUP="$(BAZEL_STARTUP)"; \
	STARTUP_TILDE=$$(echo "$$RAW_STARTUP" | sed 's|$(HOME)|~|g'); \
	CLEAN_STARTUP=$$(echo "$$STARTUP_TILDE" | sed 's/ --/ \\\n        --/g'); \
	echo "BAZEL_CXX=$(ABS_CXX) bazel \\"; \
	echo "        $$CLEAN_STARTUP \\"; \
	echo "     $(1) $(2) \\"; \
	( \
        $(foreach flag,$(strip $(3)),echo "        $(call relativize-tildeify ,$(flag)) \\";) \
		$(if $(filter true,$(4)),\
			$(if $(VALGRIND_OUT),\
				echo "        --run_under=\"$(VALGRIND) $(VALGRIND_FLAGS) \\" && \
				echo "                     $(call relativize,$(VALGRIND_OUT))\"";,\
				echo "        --run_under=\"$(VALGRIND) $(VALGRIND_FLAGS)\"";)\
		) \
	) | sed '$$s/ \\$$//'; \
	echo "-----------------------------------------------------------------"
endef

define banner-bazel-build
    @echo "-----------------------------------------------------------------"
    @echo ">>> Bazel Build"
    @echo "-----------------------------------------------------------------"
    @$(call banner-bazel-action,build,//...,$(BAZEL_BUILD_FLAGS))
endef

define banner-bazel-run
    @echo "-----------------------------------------------------------------"
    @echo ">>> Bazel Run Target"
    @echo "-----------------------------------------------------------------"
    @$(call banner-bazel-action,run,$(BAZEL_RUN_TARGET),$(BAZEL_RUN_FLAGS))
endef

define banner-bazel-memcheck
	@echo "-----------------------------------------------------------------"
    @echo ">>> Bazel Run Valgrind"
	@echo "-----------------------------------------------------------------"
	@$(call banner-bazel-action,run,$(BAZEL_RUN_TARGET),$(BAZEL_BUILD_FLAGS),true)
endef

define banner-bazel-unit
    @echo "-----------------------------------------------------------------"
    @echo ">>> Bazel Run Unit Tests (GTest)"
    @echo "-----------------------------------------------------------------"
    @$(call banner-bazel-action,test,$(BAZEL_UNIT_TARGET),$(BAZEL_TEST_FLAGS))
endef

define banner-bazel-integration
    @echo "-----------------------------------------------------------------"
    @echo ">>> Bazel Run Integration Tests (GTest)"
    @echo "-----------------------------------------------------------------"
    @$(call banner-bazel-action,test,$(BAZEL_INTEG_TARGET),$(BAZEL_TEST_FLAGS))
endef

define banner-bazel-test
    @echo "-----------------------------------------------------------------"
    @echo ">>> Bazel Run Test Suite (GTest)"
    @echo "-----------------------------------------------------------------"
    @$(call banner-bazel-action,test,$(BAZEL_TEST_TARGET),$(BAZEL_TEST_FLAGS))
endef

# Formatting: Tildeify, Strip local workspace path, then break into lines
# $(1): one of the possible values of SANITIZER: none, mem, asan, tsan
# $(2): literal unquoted text "expunge" to apply the flag --expunge, or dont_expunge (or anything else) to omit it
define banner-bazel-clean
	RAW_STARTUP="$(call bazel-startup,$(1))"; \
	RAW_OPTIONS="$(call relativize,$(BAZEL_CMD_OPTS))$(call get-expunge-flag,$(2))"; \
	STARTUP_TILDE=$$(echo "$$RAW_STARTUP" | sed 's|$(HOME)|~|g'); \
	CLEAN_STARTUP=$$(echo "$$STARTUP_TILDE" | sed 's/ --/ \\\n    --/g'); \
	OPTIONS_TILDE=$$(echo "$$RAW_OPTIONS" | sed 's|$(HOME)|~|g'); \
	OPTIONS_LOCAL=$$(echo "$$OPTIONS_TILDE" | sed 's|$(CURDIR)/||g'); \
	CLEAN_OPTIONS=$$(echo "$$OPTIONS_LOCAL" | sed 's/ --/ \\\n    --/g'); \
	echo "bazel \\"; \
	echo "    $$CLEAN_STARTUP \\"; \
	echo "  clean \\"; \
	echo "    $$CLEAN_OPTIONS";
endef

IS_BAZEL_BUILD = $(if $(filter bazel,$(BUILD_SYSTEM)),$(if $(filter build,$(MAKECMDGOALS)),true))
IS_BAZEL_RUN   = $(if $(filter bazel,$(BUILD_SYSTEM)),$(if $(filter run run-memcheck run-memcheck-%,$(MAKECMDGOALS)),true))
IS_BAZEL_TEST  = $(if $(filter bazel,$(BUILD_SYSTEM)),$(if $(filter unit integration test,$(MAKECMDGOALS)),true))

# Do not print the symlink info banner for ephemeral container runs since the symlinkns are accessible only in shell-dev
define banner-bazel-symlinks-info
$(if $(filter true,$(INSIDE_CONTAINER)),\
    $(if $(filter true,$(_IS_EPHEMERAL)),,\
        $(if $(filter build unit integration test,$(MAKECMDGOALS)),\
            echo "-----------------------------------------------------------------",true); \
        echo ">>> Bazel Container Mapping Status:"; \
        echo "--> Symlinks Mapped to (they point to the binaries of your last ran target):"; \
        echo "      /tmp/symlinks/bazel-bin/"; \
        echo "      /tmp/symlinks/bazel-out/"; \
        echo "      /tmp/symlinks/bazel-$(CPP_PROJECT_NAME)/"; \
        echo "      /tmp/symlinks/bazel-testlogs/"; \
        echo "--> 3rd Party Libraries Stored in Persistent Layer:"; \
        echo "      /tmp/symlinks/bazel-$(CPP_PROJECT_NAME)/external/"; \
        echo "--> Artifacts Projected Back to Host:"; \
        echo "      $(ARTIFACT_CTX)/bazel_*/";))
endef

define banner-bazel-symlinks-info-build
	@$(if $(filter true,$(IS_BAZEL_BUILD)),$(banner-bazel-symlinks-info))
endef

define banner-bazel-symlinks-info-run
	@$(if $(filter true,$(IS_BAZEL_RUN)),$(banner-bazel-symlinks-info))
endef

define banner-bazel-symlinks-info-test
	@$(if $(filter true,$(IS_BAZEL_TEST)),$(banner-bazel-symlinks-info))
endef

define banner-shell-dev
    @echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    @echo "Spawning Interactive Development Container for Building Binaries"
    @echo "GUEST_OS=$(GUEST_OS), OS_VER=$(OS_VER), PROJECT_NICK=$(PROJECT_NICK), BUILDER_ROLE=$(BUILDER_ROLE)"
    @echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    @echo "$(subst $(subst ,, ), \\$(newline),$(strip $(_PUBLIC_CONTAINER_ARGS))) \\"
    @echo "$(COMPOSE_CMD) -f docker/docker-compose.yml run $(RUN_QUIET) --rm $(SERVICE_BUILDER) env _SYNOPSIS_FIRED= bash"
endef

define banner-shell-prod
    @echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    @echo "Spawning Interactive Production Container for Running Pre-built Binaries"
    @echo "GUEST_OS=$(GUEST_OS), OS_VER=$(OS_VER), PROJECT_NICK=$(PROJECT_NICK)"
    @echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    @echo "$(subst $(subst ,, ), \\$(newline),$(strip $(_PUBLIC_CONTAINER_ARGS))) \\"
    @echo "$(COMPOSE_CMD) -f docker/docker-compose.yml run $(RUN_QUIET) --rm $(SERVICE_RUNTIME) bash"
endef

define banner-shell-exec
    @echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    @echo "Attaching shell to running container: $(RUNNING_HARNESS_CONTAINERS)"
    @echo "PROJECT_NICK=$(PROJECT_NICK)"
    @echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    @echo "$(CONTAINER_ENGINE) exec -it $(RUNNING_HARNESS_CONTAINERS) env _SYNOPSIS_FIRED= bash"
endef

define banner-shell-exec-root
    @echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    @echo "Attaching shell to running container: $(RUNNING_HARNESS_CONTAINERS)"
    @echo "PROJECT_NICK=$(PROJECT_NICK)"
    @echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
    @echo "$(CONTAINER_ENGINE) exec -it --user root $(RUNNING_HARNESS_CONTAINERS) env _SYNOPSIS_FIRED= bash"
endef

define banner-shell-dev-build
    @echo "make -f Makefile.guest build$(if $(filter-out native,$(ARCH)),-$(ARCH)) \\" && \
    echo "        $(subst $(subst ,, ), \\$(newline)        ,$(strip $(filter-out _%,$(_PUBLIC_MAKE_ARGS_GUEST)) \
        $(if $(filter make,$(BUILD_SYSTEM)),-j$(NPROCS))))"
endef

define banner-shell-dev-run
    @$(banner-hot-separator-stamp-file-guest-dev)
    @echo "make -f Makefile.guest run$(if $(filter-out native,$(ARCH)),-$(ARCH)) \\" && \
    echo "        $(subst $(subst ,, ), \\$(newline)        ,$(strip $(filter-out _%,$(_PUBLIC_MAKE_ARGS_GUEST))))"
endef
