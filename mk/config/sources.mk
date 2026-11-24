# ==============================================================================
# Generic Target Discovery & Binary Conventions (Zero Target Pollution)
# ==============================================================================
# Optional per-target override file if a project uses non-default binary/Bazel target names
-include $(TARGET_DIR)/.harness.mk

# Directories watched for stamp-file cache invalidation
SRC_DIRS        = $(wildcard $(TARGET_DIR)/src $(TARGET_DIR)/include $(TARGET_DIR)/tests)

# Harness-internal formatting scope (never modifies read-only $(TARGET_DIR))
UNTABIFY_DIRS   := scripts docker
UNTABIFY_EXTS   := -name "*.cmake" \
                   -o -name "*.sh" \
                   -o -name "*.py" \
                   -o -name "*.yml" \
                   -o -name "*.yaml" \
                   -o -name "Dockerfile*"

# Default executable & Bazel target conventions (overridable via CLI or .harness.mk)
BIN_APP_NAME          	?= main
BIN_APP_PATH           	= $(BIN_DIR)/$(BIN_APP_NAME)
BIN_APP_PATH_ARTIFACT	= $(ARTIFACT_BIN)/$(BIN_APP_NAME)

BAZEL_RUN_TARGET		?= //:main
BAZEL_UNIT_TARGET     	?= //tests/unit/...
BAZEL_INTEG_TARGET    	?= //tests/integration/...
BAZEL_TEST_TARGET     	?= //tests/...
