IMAGE      ?= localhost/fakefish-pikvm
TAG        ?= latest
CORE_IMAGE ?= localhost/fakefish-core:latest
# Extra flags for podman build. --pull=never stops podman from replacing a core you have just
# built locally with an older one of the same name from a registry.
BUILD_FLAGS ?=

.PHONY: build test

## Build the provider image. Build the core first: `make -C ../fakefish-ipmi core`.
build:
	podman build --network host $(BUILD_FLAGS) -f Containerfile --build-arg CORE_IMAGE=$(CORE_IMAGE) -t $(IMAGE):$(TAG) .

## Run the scripts against a fake kvmd on localhost (no KVM needed).
test:
	tests/run.sh

## Push to a registry:  make push REGISTRY=registry.example.com/org   (podman login first)
push:
	@test -n "$(REGISTRY)" || { echo "set REGISTRY=<registry>/<org>"; exit 1; }
	podman tag $(IMAGE):$(TAG) $(REGISTRY)/fakefish-pikvm:$(TAG)
	podman push $(REGISTRY)/fakefish-pikvm:$(TAG)
