include mk/rules/banners.mk

ifeq ($(FORCE_NPROCS_EQ_1),true)
    # Single-thread mode for debug diagnostics
    NPROCS := 1
else
    # Calculate available hardware cores based on host platform properties; RAW_PROCS is portable across Linux and macOS
	RAW_PROCS 		:= $(shell nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo $(SPARE_PROCS))
	WORKER_PROCS	:= $(shell expr $(RAW_PROCS) - $(SPARE_PROCS))
	NPROCS         	:= $(if $(filter -% 0,$(WORKER_PROCS)),1,$(WORKER_PROCS))
endif

# Centralized Directory Creation Targets Pattern Rule (Universally Shared - NOT Phony!)
$(ARTIFACT_DIRS_TO_CREATE):
	@mkdir -p $@

# $(1) = path of a compilation-specific stamp file to be touched
# $(2) = optional bool flag to indicate whether touch should be skipped (true) or touched (omitted or explicitly false)
define _touch-compilation-config-impl
	if [ "$(strip $(2))" != "true" ]; then \
		touch "$(strip $(1))" && \
		echo ">>> touch $(strip $(1))" && \
		$(banner-hot-run-separator); \
	fi
endef

# $(1) = path of a compilation-specific stamp file (Host and Ephemeral loops)
define touch-compilation-config
	$(call _touch-compilation-config-impl,$(1))
endef

# $(1) = path of a compilation-specific stamp file (Skips touching if ephemeral)
# Touches in interactive container; skips in _IS_EPHEMERAL because --rm destroys /tmp/build as soon as container exits
define touch-compilation-config-guest-dev
	$(call _touch-compilation-config-impl,$(1),$(if $(filter true,$(_IS_EPHEMERAL)),true,false))
endef

# $(1) = path of a compilation-specific stamp file (Only touches if uninstrumented)
define touch-compilation-config-guest-prod
	$(call _touch-compilation-config-impl,$(1),$(if $(filter none,$(SANITIZER)),false,true))
endef

.PHONY: bootstrap .synopsis

bootstrap:
	@if [ ! -d ".venv" ]; then \
		python3 -m venv .venv; \
	fi
	@.venv/bin/pip install --upgrade pip -q
	@.venv/bin/pip install -r requirements.txt -q
	@if [ -d ".git" ]; then \
		.venv/bin/pre-commit install > /dev/null 2>&1; \
	fi
	@echo "Virtual Python Environment setup complete. You may run: "
	@echo "    source .venv/bin/activate"
	@echo "to use e.g. "
	@echo '    pytest tests/meta/test_orchestrator.py -xvs -k "test_partial_name"'
	@echo "Alternatively (without sourcing the environment) just do e.g."
	@echo "    .venv/bin/pytest tests/meta/test_orchestrator.py -xvs"
	@echo ""
	@echo "To enable CLI hotkeys in your current shell, run:"
	@echo '    for f in scripts/cli_hotkeys/host/*.inputrc; do [ -f "$$f" ] && bind -f "$$f"; done'
	@echo '    for f in scripts/cli_hotkeys/guest_interactive/*.inputrc; do [ -f "$$f" ] && bind -f "$$f"; done'
	@echo '    for f in scripts/cli_hotkeys/guest_ephemeral/*.inputrc; do [ -f "$$f" ] && bind -f "$$f"; done'
	@#
	@# If you copy-paste the above line directly from this file into Bash terminal, it must be single "$" as in:
	@#		   for f in scripts/cli_hotkeys/host/*.inputrc; do [ -f "$f" ] && bind -f "$f"; done
	@#		   for f in scripts/cli_hotkeys/guest_interactive/*.inputrc; do [ -f "$f" ] && bind -f "$f"; done
	@#		   for f in scripts/cli_hotkeys/guest_ephemeral/*.inputrc; do [ -f "$f" ] && bind -f "$f"; done

.synopsis:
ifeq ($(_SYNOPSIS_FIRED),)
	@$(banner-synopsis)
	$(eval export _SYNOPSIS_FIRED := true)
endif

# ==============================================================================
# Clean Commands Invocation Variation:
# On host (including ephemeral container cleans)
# make -f Makefile.host clean
# make -f Makefile.host clean host
# make -f Makefile.host clean guest

# make -f Makefile.host clean-deps
# make -f Makefile.host clean-deps host
# make -f Makefile.host clean-deps guest

# make -f Makefile.host clean-expunge
# make -f Makefile.host clean-expunge host
# make -f Makefile.host clean-expunge guest

# make -f Makefile.host clean-expunge-deps
# make -f Makefile.host clean-expunge-deps host
# make -f Makefile.host clean-expunge-deps guest

# In interactive container (shell-dev) - here positional trailing modifier keywords: host or guest, are allowed
# (e.g. due to accidental muscle memory) but they silently do same action as no modifier
# make -f Makefile.guest clean
# make -f Makefile.guest clean-deps
# make -f Makefile.guest clean-expunge
# make -f Makefile.guest clean-expunge-deps
# ==============================================================================
.PHONY: host guest guest-all clean clean-deps clean-expunge clean-expunge-deps

host guest guest-all:
	@:
	@# The empty goals are positional keywords that serve as action modifiers applied after the main clean* targets:
	@#   make -f Makefile.host clean-expunge
	@#   make -f Makefile.host clean-expunge host
	@#   make -f Makefile.host clean-expunge guest
	@#   make -f Makefile.host clean-expunge guest-all

# If no host/guest modifier is supplied on the CLI, BOTH flags default natively to 'true'
# except when in shell-dev (when INSIDE_CONTAINER = true) to prevent errors due to cleaning of nested container
LAUNCH_LOCAL_CLEAN 		:= $(if $(filter true,$(INSIDE_CONTAINER)),\
								true,\
								$(if $(filter host,$(MAKECMDGOALS)),true,\
									$(if $(filter guest guest-all,$(MAKECMDGOALS)),false,true)))

LAUNCH_EPHEMERAL_CLEAN 	:= $(if $(filter true,$(INSIDE_CONTAINER)),\
								false,\
								$(if $(filter guest guest-all,$(MAKECMDGOALS)),true,\
									$(if $(filter host,$(MAKECMDGOALS)),false,true)))

clean:
	@$(if $(filter true,$(LAUNCH_LOCAL_CLEAN)),\
		$(call clean-routine,Clean & Keep Dependencies,dont_expunge,dont_delete_deps))
	@$(if $(filter true,$(LAUNCH_EPHEMERAL_CLEAN)),\
		$(COMPOSE_RUN) --rm $(SERVICE_BUILDER) make -f Makefile.guest clean $(filter guest-all,$(MAKECMDGOALS)))

clean-deps:
	@$(if $(filter true,$(LAUNCH_LOCAL_CLEAN)),\
		$(call clean-routine,Clean & Remove Dependencies,dont_expunge,delete_deps))
	@$(if $(filter true,$(LAUNCH_EPHEMERAL_CLEAN)),\
		$(COMPOSE_RUN) --rm $(SERVICE_BUILDER) make -f Makefile.guest clean-deps $(filter guest-all,$(MAKECMDGOALS)))

clean-expunge:
	@$(if $(filter true,$(LAUNCH_LOCAL_CLEAN)),\
		$(call clean-routine,Clean & Keep Dependencies & Purge Bazel Cache,expunge,dont_delete_deps))
	@$(if $(filter true,$(LAUNCH_EPHEMERAL_CLEAN)),\
		$(COMPOSE_RUN) --rm $(SERVICE_BUILDER) make -f Makefile.guest clean-expunge $(filter guest-all,$(MAKECMDGOALS)))

clean-expunge-deps:
	@$(if $(filter true,$(LAUNCH_LOCAL_CLEAN)),\
		$(call clean-routine,Clean & Remove Dependencies & Purge Bazel Cache,expunge,delete_deps))
	@$(if $(filter true,$(LAUNCH_EPHEMERAL_CLEAN)),\
		$(COMPOSE_RUN) --rm $(SERVICE_BUILDER) make -f Makefile.guest clean-expunge-deps $(filter guest-all,$(MAKECMDGOALS)))

# $(1): text to display
# $(2): literal unquoted text "expunge" to apply the flag --expunge, or dont_expunge (or anything else) to omit it
# $(3): literal unquoted text "delete_deps" to apply the flag --expunge, or dont_expunge (or anything else) to omit it
# Semicolon balances the shell line loop if bazel tasks are skipped
define clean-routine
	echo "==> $(1): [Context: $(EXECUTION_LANDSCAPE)]"; \
	$(if $(filter true,$(INSIDE_CONTAINER)),$(call clean-guest,$(3)),$(call clean-host,$(3))) \
	$(call bazel-clean-routine,none,$(2)); \
	$(call bazel-clean-routine,mem_leakcheck,$(2)); \
	$(call bazel-clean-routine,mem_cachegrind,$(2)); \
	$(call bazel-clean-routine,mem_callgrind,$(2)); \
	$(call bazel-clean-routine,mem_helgrind,$(2)); \
	$(call bazel-clean-routine,mem_massif,$(2)); \
	$(call bazel-clean-routine,asan,$(2)); \
	$(call bazel-clean-routine,tsan,$(2)); \
	echo ""
endef

CTX_PREFIX 		:= $(if $(filter true,$(INSIDE_CONTAINER)),$(GUEST_OS)_$(OS_VER),host)
ROOT_PATTERN 	:= $(if $(WIPE_ALL_ARTIFACT_GUESTS_FROM_WITHIN_CONTAINER),root_*,root_$(CTX_PREFIX)_*)

# Strip the leading 'root_' prefix to recover the suffix expected by $(call bazel-startup,...)
# $(1): sanitizer token: none, asan, tsan, or mem_$(VALGRIND_TOOL)
# $(2): literal unquoted text "expunge" to apply --expunge, or dont_expunge to omit it
# Skips 'bazel <BAZEL_STARTUP> clean $(BAZEL_CMD_OPTS)' when a matching **/root_*/ is already clean:
#   - when "$(2)" = "expunge": skipped if root_*/ itself is empty
#   - when "$(2)" != "expunge": skipped if root_*/*/execroot/* is empty
define bazel-clean-routine
	for root_dir in $(BAZEL_ROOT_BASE)/$(ROOT_PATTERN)_$(1); do \
		if [ -d "$$root_dir" ] && \
		   { { [ "$(2)" = "expunge" ] && [ -n "$$(ls -A "$$root_dir" 2>/dev/null)" ]; } || \
		     { [ "$(2)" != "expunge" ] && \
		       [ -n "$$(find "$$root_dir" -mindepth 3 -maxdepth 3 -path "*/execroot/*" 2>/dev/null)" ]; }; }; then \
			ROOT_SUFFIX=$$(basename "$$root_dir" | sed 's/^root_//'); \
			TARGET_OS_VER=$$(echo "$$ROOT_SUFFIX" | rev | cut -d'_' -f4- | rev); \
			$(call banner-bazel-clean,$$ROOT_SUFFIX,$(2)) \
			if [ -d "$(CPP_PROJECT_DIR)" ] && [ "$$TARGET_OS_VER" = "$(CTX_PREFIX)" ]; then \
				(cd "$(CPP_PROJECT_DIR)" && bazel $(call bazel-startup,$$ROOT_SUFFIX) clean $(BAZEL_CMD_OPTS) \
					$(call get-expunge-flag,$(2))) 2>/dev/null || true; \
			fi; \
			if [ "$(2)" = "expunge" ]; then \
				rm -rf "$$root_dir" 2>/dev/null || true; \
			elif [ "$$TARGET_OS_VER" != "$(CTX_PREFIX)" ]; then \
				rm -rf "$$root_dir"/*/execroot/* 2>/dev/null || true; \
			fi; \
		fi; \
	done
endef

# $(1): literal unquoted text "expunge" to apply the flag --expunge, or dont_expunge (or anything else) to omit it
get-expunge-flag = $(if $(filter expunge,$(1)), --expunge)

# Only wipes localized container scratchpads and either the ACTIVE Guest OS folder or all Guest OS folders, and possibly dependencies
# $(1): literal unquoted text "delete_deps" to apply the flag --expunge, or dont_expunge (or anything else) to omit it
define clean-guest
	$(call clean-dir,/tmp/build) \
	$(if $(CPP_PROJECT_NAME),\
		$(call clean-dir,$(ARTIFACT_CTX)) \
		$(if $(WIPE_ALL_ARTIFACT_GUESTS_FROM_WITHIN_CONTAINER),\
			$(call clean-dir,$(ARTIFACT_GUEST_DIRS_TO_PURGE))) \
		rmdir --ignore-fail-on-non-empty $(ARTIFACT_BASE) 2>/dev/null || true;) \
	$(if $(filter delete_deps,$(1)),\
		$(call clean-dir,\
			/tmp/cmake_3rdparty_cache/* \
			/tmp/bazel_repository_cache/cache/*))
endef

# Delete build Debris & Cache on the Host Machine
# $(1): literal unquoted text "delete_deps" to apply the flag --expunge, or dont_expunge (or anything else) to omit it
define clean-host
	$(call clean-dir,build) \
	$(if $(CPP_PROJECT_NAME),\
		$(call clean-dir,$(ARTIFACT_CTX)) \
		$(if $(WIPE_ALL_ARTIFACT_GUESTS_FROM_WITHIN_HOST),\
			$(CLEAN_GUESTS_OR_WARN_BUSY_CONTAINERS)) \
		rmdir --ignore-fail-on-non-empty $(ARTIFACT_BASE) 2>/dev/null || true;) \
	$(if $(filter delete_deps,$(1)),\
		$(call clean-dir,\
			external/* \
			$(HOME)/.cache/bazel/$(PROJECT_NAME)/cache/*))
endef

WARN_BUSY_CONTAINER = \
	echo "WARNING: Skipping 'guest-all' clean because harness container is active:"; \
	echo "  $(RUNNING_HARNESS_CONTAINERS)";

CLEAN_GUESTS_OR_WARN_BUSY_CONTAINERS = $(if $(RUNNING_HARNESS_CONTAINERS),\
	$(WARN_BUSY_CONTAINER),\
	$(call clean-dir,$(ARTIFACT_GUEST_DIRS_TO_PURGE)))

# The Validation Guard: Only output or run commands if the argument list contains real files!
# $(1): file path to remove
define clean-file
	$(if $(strip $(1)),\
		echo "rm -f $(call tildeify,$(1))"; \
		rm -f $(1) 2>/dev/null || true;)
endef

# $(1): directory path to remove
define clean-dir
	$(if $(strip $(1)),\
		echo "rm -rf $(call tildeify,$(1))"; \
		rm -rf $(1) 2>/dev/null || true;)
endef

# ==============================================================================
# Macro functions to copy build artifacts and runtime logs to artifacts dir
# ==============================================================================
.PHONY: .copy-build-artifacts .copy-runtime-artifacts

.copy-build-artifacts .copy-runtime-artifacts: IS_VERIFY	:= $(filter verify-%,$(MAKECMDGOALS))
.copy-build-artifacts .copy-runtime-artifacts: WANTS_COPY 	:= $(filter copy-artifacts,$(MAKECMDGOALS))

# Omit copy cycles for verify-*-all targets (full config matrix sweeps) unless accompanied by 'copy-artifacts' modifier.
.copy-build-artifacts:
	@# If it's a verify target AND the user explicitly asked for a copy, copy it! If not verify target, always copy it!
	$(if $(IS_VERIFY),\
		$(if $(WANTS_COPY),$(copy-build-artifacts)),\
		$(copy-build-artifacts))

.copy-runtime-artifacts:
	$(if $(IS_VERIFY),\
		$(if $(WANTS_COPY),$(copy-runtime-artifacts)),\
		$(copy-runtime-artifacts))

ifeq ($(INSIDE_CONTAINER),true)
    BANNER_COPY_BUILD := Projecting container's build targets to host's convenience dir:
    BANNER_COPY_LOGS  := Projecting container's runtime logs to host's convenience dir:
else
    BANNER_COPY_BUILD := Copying host's build targets to host's convenience dir:
    BANNER_COPY_LOGS  := Copying host's runtime logs to host's convenience dir:
endif

# Extracts bare shared library filenames from readelf -d lines which are in this form:
#   0x0000000000000001 (NEEDED)   Shared library: [libtool2.so]  -->  libtool2.so
EXTRACT_NEEDED_LIBS_AWK := '/\(NEEDED\)/ {gsub(/\[|\]/, "", $$5); print $$5}'

define copy-build-artifacts
	@$(call banner-line1,$(BANNER_COPY_BUILD) $(ARTIFACT_SUBBASE))
	@if [ -f "$(BIN_APP_PATH)" ]; then \
		echo "[BIN] $(BIN_APP_PATH) -> $(ARTIFACT_BIN)/$$(basename "$(BIN_APP_PATH)")"; \
		cp -f $(BIN_APP_PATH) $(ARTIFACT_BIN); \
	else \
		echo "[ERROR] Compiled executable binary not found at source path: '$(BIN_APP_PATH)'"; \
		exit 1; \
	fi
	@# 1. Extract all dynamic shared libraries (system + project) listed in the binary's ELF header
	@# 2. Search for each library inside $(LIB_DIR); system libs (libc.so, etc.) won't exist there and are skipped
	@# 3. Copy only matching project shared libraries into $(ARTIFACT_LIB)
	@readelf -d "$(BIN_APP_PATH)" 2>/dev/null | awk $(EXTRACT_NEEDED_LIBS_AWK) | \
		while read -r lib_name; do \
			FOUND_LIB=$$(find -L $(LIB_DIR) -name "$$lib_name" -print -quit 2>/dev/null); \
			if [ -f "$$FOUND_LIB" ]; then \
				REL_PATH=$$(echo "$$FOUND_LIB" | sed 's|$(CURDIR)/||'); \
				echo "[LIB] $$REL_PATH -> $(ARTIFACT_LIB)/$$lib_name"; \
				cp -f "$$FOUND_LIB" "$(ARTIFACT_LIB)/$$lib_name"; \
			fi; \
		done || true
endef

# If you add e.g. ARTIFACT_CSV in mk/rules/layout.mk, be sure to augment this macro body by following a similar pattern
define copy-runtime-artifacts
	@# Scan directories upfront and only print the banner if new files exist to be synchronized
	@LOGS_FOUND=false; \
	for f in $(RUNTIME_LOG_DIR)/txt/*.txt $(RUNTIME_LOG_DIR)/json/*.json; do \
		if [ -e "$$f" ]; then LOGS_FOUND=true; break; fi; \
	done; \
	if [ "$$LOGS_FOUND" = "true" ]; then \
		$(call banner-line1,$(BANNER_COPY_LOGS) $(ARTIFACT_TXT)); \
		for f in $(RUNTIME_LOG_DIR)/txt/*.txt; do \
			if [ -e "$$f" ]; then \
				echo "[LOG] $$f -> $(ARTIFACT_TXT)/$$(basename "$$f")"; \
				cp -f "$$f" $(ARTIFACT_TXT); \
			fi; \
		done; \
		for f in $(RUNTIME_LOG_DIR)/json/*.json; do \
			if [ -e "$$f" ]; then \
				echo "[LOG] $$f -> $(ARTIFACT_JSON)/$$(basename "$$f")"; \
				cp -f "$$f" $(ARTIFACT_JSON); \
			fi; \
		done; \
	fi
endef

.PHONY: ccache-stats ccache-clear

ccache-stats:
	@echo "==> Show CCache Stats"
	@ccache -s

ccache-clear:
	@echo "==> Clearing Compiler CCache Layers"
	@ccache -C
