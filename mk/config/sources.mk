# ==============================================================================
# Generic Target Discovery & Binary Conventions (Zero Target Pollution)
# ==============================================================================
# Directory of C++ code under test:
# - Inside container: mounted at /workspace/project
# - On host: CLI override CPP_PROJECT_DIR=..., or symlink ./project_under_harness, or parent dir (submodule mode)
ifeq ($(INSIDE_CONTAINER),true)
    # Inside container: docker-compose bind-mounts the host repo here
    CPP_PROJECT_DIR ?= /workspace/project/$(CPP_PROJECT_NAME)
else
    ifeq ($(origin CPP_PROJECT_DIR),undefined)
        # Mode 1 (Symlink): user created ./project_under_harness -> /path/to/repo (or ./project_under_harness/<name>)
        ifneq ($(wildcard $(CURDIR)/project_under_harness),)
            CPP_PROJECT_DIR := $(realpath $(CURDIR)/project_under_harness)
        # Mode 2 (Git Submodule): harness sits inside /path/to/repo/harness/
        else ifneq ($(wildcard $(CURDIR)/../CMakeLists.txt $(CURDIR)/../MODULE.bazel $(CURDIR)/../BUILD.bazel),)
            CPP_PROJECT_DIR := $(abspath $(CURDIR)/..)
        endif
    else
        # Mode 3 (CLI / wrapper script): user passed CPP_PROJECT_DIR=...; normalize to canonical path
        override CPP_PROJECT_DIR := $(realpath $(CPP_PROJECT_DIR))
    endif
endif

CPP_PROJECT_NAME ?= $(notdir $(patsubst %/,%,$(CPP_PROJECT_DIR)))

# Optional per-target override file if a project uses non-default binary/Bazel target names or ALLOWED_ARCHES
ifneq ($(CPP_PROJECT_DIR),)
    -include $(CPP_PROJECT_DIR)/.harness.mk
endif

export CPP_PROJECT_DIR CPP_PROJECT_NAME

# Directories watched for stamp-file cache invalidation
SRC_DIRS        = $(wildcard $(CPP_PROJECT_DIR)/src $(CPP_PROJECT_DIR)/include $(CPP_PROJECT_DIR)/tests)
UNTABIFY_DIRS   := scripts docker $(if $(filter true,$(FORMAT_CPP_PROJECT)),$(SRC_DIRS))

CPP_EXTS        := $(strip -name "*.c" -o -name "*.h" \
                    -o -name "*.cc" -o -name "*.hn" \
                    -o -name "*.cpp" -o -name "*.hpp" \
                    -o -name "*.cxx" -o -name "*.hxx" \
                    -o -name "*.cppm" -o -name "*.ixx")

UNTABIFY_EXTS   := $(strip -name "*.build" \
                    -o -name "*.cmake" \
                    -o -name CMakeLists.txt" \
                    -o -name "*.sh" \
                    -o -name "*.py" \
                    -o -name "*.yml" \
                    -o -name "*.yaml" \
                    -o -name "Dockerfile*" \
                    $(if $(filter true,$(FORMAT_CPP_PROJECT)),$(CPP_EXTS)))

# Default executable & Bazel target conventions (overridable via CLI or .harness.mk)
BIN_APP_NAME          	?= main
BIN_APP_PATH           	= $(BIN_DIR)/$(BIN_APP_NAME)
BIN_APP_PATH_ARTIFACT	= $(ARTIFACT_BIN)/$(BIN_APP_NAME)

BAZEL_RUN_TARGET		?= //:main
BAZEL_UNIT_TARGET     	?= //tests/unit/...
BAZEL_INTEG_TARGET    	?= //tests/integration/...
BAZEL_TEST_TARGET     	?= //tests/...
