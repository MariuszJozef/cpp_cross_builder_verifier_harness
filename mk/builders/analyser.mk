# ==============================================================================
# Static, Dynamic Analysis & Formatting Targets
# ==============================================================================
.PHONY: cppcheck-17 cppcheck-20 cppcheck-23 .cppcheck \
		.host-run-memcheck .guest-run-memcheck run-memcheck .memcheck \
		untabify format

# ------------------------------------------------------------------------------
# Static Analysis (Cppcheck)
# ------------------------------------------------------------------------------
# Map C++ dialect aliases (e.g., 2a -> 20) for tools that expect standard numbers
CPPCHECK_STD := $(if $(filter 2a,$(CPP_VER)),20,$(CPP_VER))
CPPCHECK_FLAGS := --enable=warning,style,performance,portability \
                  --std=c++$(CPPCHECK_STD) \
                  --language=c++ \
                  --suppress=missingIncludeSystem \
                  --suppress=unusedStructMember \
                  --inline-suppr \
                  --error-exitcode=1

ifeq ($(strip $(MISRA)),true)
    CPPCHECK_FLAGS += --addon=$(CURDIR)/misra
endif

cppcheck-17:
	@$(MAKE) -f $(firstword $(MAKEFILE_LIST)) .cppcheck CPP_VER=17

cppcheck-20:
	@$(MAKE) -f $(firstword $(MAKEFILE_LIST)) .cppcheck CPP_VER=20

cppcheck-23:
	@$(MAKE) -f $(firstword $(MAKEFILE_LIST)) .cppcheck CPP_VER=23

.cppcheck:
	$(banner-cppcheck)
	@$(CPPCHECK) $(CPPCHECK_FLAGS) $(SRC_DIRS); \
	$(banner-status-cppcheck)

# ------------------------------------------------------------------------------
# Dynamic Analysis (Valgrind)
# ------------------------------------------------------------------------------
.host-run-memcheck:  host-build
	@# pass down VALGRIND_TOOL down to .memcheck  submake
	@$(MAKE) -f $(firstword $(MAKEFILE_LIST)) .memcheck $(MAKE_ARGS_HOST) VALGRIND_TOOL=$(VALGRIND_TOOL)

.run-memcheck: build
	@$(MAKE) -f $(firstword $(MAKEFILE_LIST)) .memcheck $(MAKE_ARGS_HOST) VALGRIND_TOOL=$(VALGRIND_TOOL)

ifeq ($(BUILD_SYSTEM),cmake)
    .guest-run-memcheck: .cmake-build
else ifeq ($(BUILD_SYSTEM),bazel)
    .guest-run-memcheck: .bazel-build
endif
.guest-run-memcheck: | $(ARTIFACT_BIN) $(ARTIFACT_LIB)
	@$(MAKE) -f $(firstword $(MAKEFILE_LIST)) .copy-build-artifacts
	@$(MAKE) -f $(firstword $(MAKEFILE_LIST)) .memcheck $(MAKE_ARGS_HOST) VALGRIND_TOOL=$(VALGRIND_TOOL)

.memcheck: | $(ARTIFACT_RUN)
ifeq ($(BUILD_SYSTEM),bazel)
	@$(call banner-memcheck,true)
	@# Tolerate a Bazel execution crash to let the status macro catch and format the failure code
	-@$(MAKE) -f $(firstword $(MAKEFILE_LIST)) .memcheck-bazel VALGRIND_TOOL=$(VALGRIND_TOOL); \
	$(banner-status-memcheck)
else
	@# Handles both CMake and Native Make builders; BIN_APP_PATH resolves correctly on host and guest
	@$(call banner-memcheck,false)
	-@$(VALGRIND) $(VALGRIND_FLAGS) $(VALGRIND_OUT) $(BIN_APP_PATH); \
	$(banner-status-memcheck)
endif
	@$(MAKE) -f $(firstword $(MAKEFILE_LIST)) .copy-runtime-artifacts

# ------------------------------------------------------------------------------
# Code Formatting
# ------------------------------------------------------------------------------
# Filter out directories that do not physically exist on disk right now
EXISTING_UNTABIFY_DIRS := $(wildcard $(UNTABIFY_DIRS))

untabify:
	@$(call banner-line1,Converting raw tabs to 4 spaces across source files (excluding makefiles))
 	@echo " >>> Existing directories to scan: $(EXISTING_UNTABIFY_DIRS)"
	@if [ -n "$(EXISTING_UNTABIFY_DIRS)" ]; then \
		find $(EXISTING_UNTABIFY_DIRS) -type f \( $(UNTABIFY_EXTS) \) -exec sh -c 'for f; do \
			expand -t 4 "$$f" > "$$f.tmp" && \
			chmod --reference="$$f" "$$f.tmp" && \
			mv "$$f.tmp" "$$f"; \
		done' _ {} + 2>/dev/null; \
		echo ">>> Untabify complete."; \
	else \
		echo ">>> No directories found for untabify expansion. Skipping."; \
	fi

# You may apply .clang-format before git commit (hooked to .pre-commit-config.yml)
format: untabify
	@$(call banner-line1,Applying clang-format across C++ translation units)
	@if [ "$(FORMAT_CPP_PROJECT)" != "true" ]; then \
		echo ">>> FORMAT_CPP_PROJECT=false; skipping external C++ formatting."; \
	elif [ ! -w "$(CPP_PROJECT_DIR)" ]; then \
		echo ">>> [WARNING] $(CPP_PROJECT_DIR) is read-only; skipping clang-format."; \
	elif command -v clang-format >/dev/null 2>&1; then \
		find $(SRC_DIRS) -type f \( -name "*.cpp" -o -name "*.hpp" \) \
			-exec clang-format -i -style=file:$(CURDIR)/.clang-format {} +; \
		echo "[SUCCESS] Code styling harmonized via local clang-format."; \
	else \
		echo "[WARNING] clang-format binary not found. Skipping style sweep."; \
	fi
