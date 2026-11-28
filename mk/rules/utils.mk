# $(1): A path to be tildeified, made relative to project root, or both
tildeify			= $(subst $(HOME),~,$(1))
relativize 			= $(subst $(CURDIR)/,,$(1))
relativize-tildeify = $(call tildeify,$(call relativize,$(1)))
