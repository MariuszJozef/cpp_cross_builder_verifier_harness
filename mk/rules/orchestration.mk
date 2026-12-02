# ~~~ To be included by Makefile.host only; not needed by Makefile.guest ~~~

# ==============================================================================
# Docker/Podman Auto-Detection & Proper Compose Command
# ==============================================================================
# --- Probe the Host OS for Executable Binaries ---
HAS_PODMAN         := $(shell command -v podman >/dev/null 2>&1 && echo yes || echo no)
HAS_DOCKER         := $(shell command -v docker >/dev/null 2>&1 && echo yes || echo no)

# --- Enforce the Core Host Container Engine Presence ---
ifeq ($(HAS_PODMAN),yes)
    CONTAINER_ENGINE := podman

    # Audit if 'podman compose version' contains the official compiled 'Docker Compose' or 'podman-compose' string
    # Query Podman's available subcommand and standalone python script plugin configurations
	# Probe if 'podman compose' is native Go or just a shell script wrap to python
    IS_NATIVE_COMPOSE := $(shell podman compose version 2>&1 | grep -iq "docker compose" && echo yes || echo no)
    HAS_OLD_COMPOSE   := $(shell command -v podman-compose >/dev/null 2>&1 && echo yes || echo no)

    ifeq ($(IS_NATIVE_COMPOSE),yes)
        # Go Native Plugin
        COMPOSE_CMD := podman compose
		RUN_QUIET   := --quiet
		_USING_FALLBACK_COMPOSE := false
    else ifeq ($(HAS_OLD_COMPOSE),yes)
        # Legacy Python fallback
        COMPOSE_CMD := podman-compose --podman-run-args="--userns=keep-id"
		RUN_QUIET   :=
		_USING_FALLBACK_COMPOSE := true
    else
        $(error [ORCHESTRATION ERROR] Podman engine found, but neither 'podman compose' nor 'podman-compose' are installed on your host system.)
    endif

else ifeq ($(HAS_DOCKER),yes)
    CONTAINER_ENGINE := docker

    # Query Docker for its official Compose V2 CLI plugin presence
    HAS_DOCKER_COMPOSE := $(shell docker compose version >/dev/null 2>&1 && echo yes || echo no)

    ifeq ($(HAS_DOCKER_COMPOSE),yes)
        COMPOSE_CMD := docker compose
		RUN_QUIET   := --quiet
    else
        $(error [ORCHESTRATION ERROR] Docker engine found, but the modern 'docker compose' V2 CLI plugin is missing. Please install docker-compose-plugin.)
    endif
	_USING_FALLBACK_COMPOSE := false
else
    # FATAL GATE: The developer machine has zero container engines installed!
    $(error [ORCHESTRATION ERROR] No compatible container engine suite detected! This framework requires either 'podman' (with compose plugins) or 'docker' (with docker-compose-plugin) to be installed on your host system.)
endif

USER_ID 	:= $(shell id -u)
GROUP_ID	:= $(shell id -g)

# Strictly limited to properties changing the physical image layer layout
IMAGE_ARGS 	:= USER_ID=$(USER_ID) \
				GROUP_ID=$(GROUP_ID) \
				BASE_IMAGE=$(BASE_IMAGE) \
				IMAGE_BUILDER=$(IMAGE_BUILDER) \
				IMAGE_RUNTIME=$(IMAGE_RUNTIME) \
				TARGET_STAGE=$(TARGET_STAGE) \
				GUEST_OS=$(GUEST_OS) \
				OS_VER=$(OS_VER) \
				CPP_PROJECT_DIR=$(or $(CPP_PROJECT_DIR),$(CURDIR)) \
				CPP_PROJECT_NAME=${CPP_PROJECT_NAME}

# Transit maps ALL active host CLI parameters cleanly into the container
CONTAINER_ARGS 	:= $(IMAGE_ARGS) $(MAKE_ARGS_HOST)
COMPOSE 		:= $(IMAGE_ARGS) $(COMPOSE_CMD) -f docker/docker-compose.yml
COMPOSE_BUILD   := $(COMPOSE) build
COMPOSE_RUN     := $(CONTAINER_ARGS) $(COMPOSE_CMD) -f docker/docker-compose.yml run $(RUN_QUIET)

define warn-fallback-compose-provider
    @if [ "$(_USING_FALLBACK_COMPOSE)" = "true" ]; then \
        echo "================================================================="; \
        echo "[ORCHESTRATION WARNING] A simulated 'podman-compose' wrapper is active."; \
        echo " >>> To unlock 10x faster caching and production stability, install the true backend engine; run:"; \
        echo " >>>   'sudo dnf install docker-compose' (Fedora)"; \
        echo " >>>   'sudo apt install docker-compose-v2' (Ubuntu/Debian)"; \
        echo " >>> Then activate the socket: 'systemctl --user enable --now podman.socket'"; \
        echo "================================================================="; \
    fi
endef
# ==============================================================================
# Podman/Docker Container Orchestration
# ==============================================================================
.PHONY: image-build image-rebuild image-prune image-nuke image-nuke-all compose-down compose-purge \
		reset-podman-compose-cmd

image-build:
	$(warn-fallback-compose-provider)
	$(banner-image-build)
	@$(COMPOSE_BUILD)

image-rebuild:
	$(warn-fallback-compose-provider)
	$(call banner-image-build,--no-cache)
	@$(COMPOSE_BUILD) --no-cache

image-prune:
	$(warn-fallback-compose-provider)
	@echo "==> Purging all stopped containers and dangling buildah/image layers..."
	-@if command -v buildah >/dev/null 2>&1; then \
		echo "buildah rm --all"; \
		buildah rm --all >/dev/null 2>&1 || true; \
	fi
	-$(CONTAINER_ENGINE) container prune -f
	-$(CONTAINER_ENGINE) image prune -f

# ==============================================================================
# SED edits
# ==============================================================================
# each new line to begin with two spaces, hyphen, space
SED_LIST_IMAGE_OR_CONTAINER_NAMES := 's/^/  - /'

# indent each image line by 8 spaces: 					s/^/        /
# append  \ to the end of every line: 					s/$$/ \\/
# remove the trailing \ from the very last line:		$$s/ \\$$//
SED_INDENT_IMAGE_OR_CONTAINER_NAMES := 's/^/        /; s/$$/ \\/; $$s/ \\$$//'

image-nuke:
	$(warn-fallback-compose-provider)
	$(banner-image-nuke)
	@CONTAINERS_TO_PURGE=$$($(CONTAINER_ENGINE) ps -a --format "{{.Names}} {{.Image}}" | \
		grep -E '$(IMAGE_BUILDER)|$(IMAGE_RUNTIME)' | awk '{print $$1}'); \
	if [ -n "$$CONTAINERS_TO_PURGE" ]; then \
		echo ">>> Force-removing active or stopped project containers:"; \
		echo "$$CONTAINERS_TO_PURGE" | sed $(SED_LIST_IMAGE_OR_CONTAINER_NAMES); \
		echo ""; \
		echo "$(CONTAINER_ENGINE) rm -f \\"; \
		echo "$$CONTAINERS_TO_PURGE" | sed $(SED_INDENT_IMAGE_OR_CONTAINER_NAMES); \
		echo ""; \
		$(CONTAINER_ENGINE) rm -f $$CONTAINERS_TO_PURGE >/dev/null 2>&1 || true; \
	fi
	@$(COMPOSE) down --volumes --remove-orphans 2>/dev/null || true
	@$(CONTAINER_ENGINE) rmi -f $(IMAGE_BUILDER) $(IMAGE_RUNTIME) 2>/dev/null || true

image-nuke-all:
	$(warn-fallback-compose-provider)
	@echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
	@echo "Purging Local Project Container Images '$(PROJECT_NICK)_*' across all OSes"
	@echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
	@CONTAINERS_TO_PURGE=$$($(CONTAINER_ENGINE) ps -a --format "{{.Names}} {{.Image}}" | \
		grep -E '$(PROJECT_NICK)_' | awk '{print $$1}'); \
	if [ -n "$$CONTAINERS_TO_PURGE" ]; then \
		echo ">>> Force-removing active or stopped project containers:"; \
		echo "$$CONTAINERS_TO_PURGE" | sed $(SED_LIST_IMAGE_OR_CONTAINER_NAMES); \
		echo ""; \
		echo "$(CONTAINER_ENGINE) rm -f \\"; \
		echo "$$CONTAINERS_TO_PURGE" | sed $(SED_INDENT_IMAGE_OR_CONTAINER_NAMES); \
		echo ""; \
		$(CONTAINER_ENGINE) rm -f $$CONTAINERS_TO_PURGE >/dev/null 2>&1 || true; \
	fi
	@# Query the local engine registry, allow matches with Podman's 'localhost/<image_name>' and Docker's '<image_name>'
	@IMAGES_TO_PURGE=$$($(CONTAINER_ENGINE) images --format "{{.Repository}}:{{.Tag}}" | \
		grep -E '$(PROJECT_NICK)_'); \
		if [ -n "$$IMAGES_TO_PURGE" ]; then \
		$(banner-image-nuke-all-compose-purge); \
		$(COMPOSE) down --volumes --remove-orphans 2>/dev/null || true; \
		echo ">>> Found project images to remove:"; \
		echo "$$IMAGES_TO_PURGE" | sed $(SED_LIST_IMAGE_OR_CONTAINER_NAMES); \
		echo ""; \
		echo "$(CONTAINER_ENGINE) rmi -f \\"; \
		echo "$$IMAGES_TO_PURGE" | sed $(SED_INDENT_IMAGE_OR_CONTAINER_NAMES); \
		echo ""; \
		$(CONTAINER_ENGINE) rmi -f $$IMAGES_TO_PURGE; \
		echo ">>> Images destroyed"; \
	else \
		echo ">>> No images matching project prefix '$(PROJECT_NICK)_*' found in local registry."; \
	fi

# Disconnects virtual bridges, unlinks interfaces, and cleanly terminates active container jobs
compose-down:
	$(warn-fallback-compose-provider)
	$(banner-compose-down)
	@$(COMPOSE) down --remove-orphans

# Performs a full tear-down and completely wipes persistent named volumes (purging all caches!)
compose-purge:
	$(warn-fallback-compose-provider)
	$(banner-compose-purge)
	@$(COMPOSE) down --volumes --remove-orphans
	@echo "[SUCCESS] Project persistent named volumes and volume caches successfully purged."
	@echo ""

reset-podman-compose-cmd:
	@# Invoke when switching between IS_NATIVE_COMPOSE := yes/no and HAS_OLD_COMPOSE := no/yes
	@echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
	@echo "Reset system to swich between the 'podman-compose' wrapper and the native 'podman compose'"
	@echo "CONTAINER_ENGINE=$(CONTAINER_ENGINE), COMPOSE_CMD=$(COMPOSE_CMD), IS_NATIVE_COMPOSE=$(IS_NATIVE_COMPOSE), HAS_OLD_COMPOSE=$(HAS_OLD_COMPOSE)"
	@echo "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
	@echo ">>> Terminating Rootless Podman Socket Daemon..."
	@echo "systemctl --user stop podman.socket"
	@systemctl --user stop podman.socket 2>/dev/null || true
	@#
	@echo ">>> Updating Podman runtime state files for the active compose provider..."
	podman system migrate
	@#
	@echo ">>> Restarting Rootless Podman Socket Daemon..."
	systemctl --user start podman.socket
	@#
	@echo ">>> Erasing Stale Persistent Volumes & Orphan Layer Cache Draws..."
	$(MAKE) -f Makefile.host compose-purge
	@echo ">>> System successfully synchronized! Workspace reset completed cleanly."

# Use = instead of := to ensure docker/podman ps is evaluated at recipe execution time, not on every unrelated make invocation
RUNNING_HARNESS_CONTAINERS = $(strip $(shell \
    $(CONTAINER_ENGINE) ps --format "{{.Names}} {{.Image}}" 2>/dev/null \
    | grep -E '$(PROJECT_NICK)_' \
    | awk '{print $$1}' || true))

define assert-no-running-containers
    $(if $(RUNNING_HARNESS_CONTAINERS),\
        $(warning *** [ORCHESTRATION ERROR] Another harness container is already running:) \
        $(warning *** [ORCHESTRATION ERROR]     $(RUNNING_HARNESS_CONTAINERS)) \
        $(warning *** [ORCHESTRATION ERROR] Exit or stop it before entering a new shell-dev or shell-prod session.) \
        $(error [ORCHESTRATION ERROR] Could not enter interactive container - blocked by another instance))
endef

.PHONY: shell-dev shell-prod shell-exec shell-exec-root guest-ccache-stats guest-ccache-clear

# Enter dev or prod container and compile/run program there
shell-dev:
	$(assert-no-running-containers)
	$(warn-fallback-compose-provider)
	@# To enable synopsis banners in interactive (shell-dev) container, must pass here _SYNOPSIS_FIRED= (empty or false)
	@# which clears the host-leak value of `_SYNOPSIS_FIRED := true` exported in .synopsis,
	$(banner-shell-dev)
	@$(COMPOSE_RUN) --rm $(SERVICE_BUILDER) env _SYNOPSIS_FIRED= bash || true

shell-prod:
	$(assert-no-running-containers)
	$(warn-fallback-compose-provider)
	$(banner-shell-prod)
	@$(COMPOSE_RUN) --rm $(SERVICE_RUNTIME) bash || true

# No need to pass GUEST_OS when running shell-exec from a second terminal because $(RUNNING_HARNESS_CONTAINERS)
# already resolved the running container name which has the correct GUEST_OS baked in.
shell-exec:
	@# Can be used with (an already running) shell-dev or shell-prod container
	$(assert-running-container)
	$(banner-shell-exec)
	@$(CONTAINER_ENGINE) exec -it $(RUNNING_HARNESS_CONTAINERS) env _SYNOPSIS_FIRED= bash || true

shell-exec-root:
	@# Can be used with (an already running) shell-dev or shell-prod container
	$(assert-running-container)
	$(banner-shell-exec-root)
	@$(CONTAINER_ENGINE) exec -it --user root $(RUNNING_HARNESS_CONTAINERS) env _SYNOPSIS_FIRED= bash || true

# Inspect compiler cache metrics inside the builder environment
guest-ccache-stats:
	$(warn-fallback-compose-provider)
	$(banner-guest-ccache-stats)
	@$(COMPOSE_RUN) --rm $(SERVICE_BUILDER) $(MAKE) -f Makefile.guest ccache-stats

# Clear compiler cache files completely
guest-ccache-clear:
	$(warn-fallback-compose-provider)
	$(banner-guest-ccache-clear)
	@$(COMPOSE_RUN) --rm $(SERVICE_BUILDER) $(MAKE) -f Makefile.guest ccache-clear
