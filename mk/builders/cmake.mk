# ==============================================================================
# CMake Dispatcher Recipes
# ==============================================================================
BIN_DIR			= $(OUT_DIR)/bin
LIB_DIR			= $(OUT_DIR)/lib
RUNTIME_LOG_DIR	= $(OUT_DIR)/$(ARTIFACT_CTX)

.PHONY: .cmake-config .cmake-build .cmake-run \
		.cmake-test .cmake-unit .cmake-integration \
        .cmake-cunit .cmake-gunit \
        .cmake-cintegration .cmake-gintegration \
        .cmake-ctest .cmake-gtest

# User-facing alias to force an intentional re-configuration
.cmake-config: $(OUT_DIR)/CMakeCache.txt

CMAKE_CROSS_FLAGS := $(strip $(if $(filter-out native,$(ARCH)),\
    -DCMAKE_SYSTEM_NAME=$(if $(filter cortexm,$(ARCH)),Generic,Linux) \
    -DCMAKE_SYSTEM_PROCESSOR=$(ARCH) \
    $(if $(filter cortexm,$(ARCH)),-DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY) \
    -DCMAKE_CROSSCOMPILING_EMULATOR="$(QEMU_RUNNER)"))

# Reconfigure automatically if the target project's CMakeLists.txt changes
$(OUT_DIR)/CMakeCache.txt: $(wildcard $(CPP_PROJECT_DIR)/CMakeLists.txt $(CPP_PROJECT_DIR)/cmake/*.cmake)
	$(banner-cmake-configure)
	cmake -S $(CPP_PROJECT_DIR) -B $(OUT_DIR) \
		-G $(CMAKE_GENERATOR) \
		-DTHIRDPARTY_SRC="$(THIRDPARTY_SRC)" \
		-DCMAKE_C_COMPILER=$(firstword $(CC)) \
		-DCMAKE_CXX_COMPILER=$(firstword $(CXX)) \
		-DCMAKE_CXX_STANDARD=$(CMAKE_CPP_VER) \
		-DCMAKE_BUILD_TYPE=$(BUILD_TYPE) \
		-DCMAKE_C_FLAGS="$(strip $(CFLAGS) $(CLANG_CROSS_TARGET_KWARG))" \
		-DCMAKE_CXX_FLAGS="$(strip $(CXXFLAGS) $(CLANG_CROSS_TARGET_KWARG))" \
		-DCMAKE_EXE_LINKER_FLAGS="$(strip $(LDFLAGS) $(CLANG_CROSS_TARGET_KWARG))" \
		-DCMAKE_SHARED_LINKER_FLAGS="$(strip $(LDFLAGS) $(CLANG_CROSS_TARGET_KWARG))" \
		-DCMAKE_C_COMPILER_LAUNCHER=ccache \
		-DCMAKE_CXX_COMPILER_LAUNCHER=ccache \
		$(CMAKE_CROSS_FLAGS) \
		--no-warn-unused-cli

# Hot runs omit cmake-config phase (check that CMakeCache.txt exists, if so ignore its modification timestamp)
.cmake-build: | $(OUT_DIR)/CMakeCache.txt
	$(banner-cmake-build)
	cmake --build $(OUT_DIR) -j$(NPROCS)

.cmake-run: .cmake-build
	$(banner-cmake-run)
	@$(EXPORT_SANITIZER_ENV) && \
	$(QEMU_RUNNER) $(BIN_APP_PATH); \
	$(banner-status-sanitizer)

.cmake-unit: .cmake-build
ifeq ($(CTEST_NOT_GTEST),true)
	@$(MAKE) -f $(firstword $(MAKEFILE_LIST)) .cmake-cunit
else
	@$(MAKE) -f $(firstword $(MAKEFILE_LIST)) .cmake-gunit
endif

.cmake-integration: .cmake-build
ifeq ($(CTEST_NOT_GTEST),true)
	@$(MAKE) -f $(firstword $(MAKEFILE_LIST)) .cmake-cintegration
else
	@$(MAKE) -f $(firstword $(MAKEFILE_LIST)) .cmake-gintegration
endif

.cmake-test: .cmake-build
ifeq ($(CTEST_NOT_GTEST),true)
	@$(MAKE) -f $(firstword $(MAKEFILE_LIST)) .cmake-ctest
else
	@$(MAKE) -f $(firstword $(MAKEFILE_LIST)) .cmake-gtest
endif

.cmake-cunit:
	$(banner-cmake-cunit)
	@$(EXPORT_SANITIZER_ENV) && \
	ctest --test-dir $(OUT_DIR) -L unit --parallel $(NPROCS) --output-on-failure

.cmake-gunit:
	$(banner-cmake-gunit)
	@$(EXPORT_SANITIZER_ENV) && \
	cmake --build $(OUT_DIR) --target unit -j$(NPROCS)

.cmake-cintegration:
	$(banner-cmake-cintegration)
	@$(EXPORT_SANITIZER_ENV) && \
	ctest --test-dir $(OUT_DIR) -L integration --parallel $(NPROCS) --output-on-failure

.cmake-gintegration:
	$(banner-cmake-gintegration)
	@$(EXPORT_SANITIZER_ENV) && \
	cmake --build $(OUT_DIR) --target integration -j$(NPROCS)

.cmake-ctest:
	$(banner-cmake-ctest)
	@$(EXPORT_SANITIZER_ENV) && \
	ctest --test-dir $(OUT_DIR) --parallel $(NPROCS) --output-on-failure

.cmake-gtest:
	$(banner-cmake-gtest)
	@$(EXPORT_SANITIZER_ENV) && \
	cmake --build $(OUT_DIR) --target all_tests -j$(NPROCS)
