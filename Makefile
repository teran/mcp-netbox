# mcp-netbox Makefile
#
# Standard R07 make interface: CI and local dev call `make <target>` rather than
# raw language commands. Go version is pinned to match go.mod (go 1.27.3).
# All recipes use tabs.

GO ?= go
GOARCH_LINT_VERSION := v1.19.0
COVERAGE_THRESHOLD ?= 95

# --- Image build variables (used by the container-image target) --------------
IMAGE ?= ghcr.io/teran/mcp-netbox
VERSION ?= local
PLATFORMS ?= linux/amd64,linux/arm64
# TAGS may be a space- or comma-separated list of image tags.
TAGS ?= $(IMAGE):$(VERSION)
comma := ,
TAGS_SPACE := $(subst $(comma), ,$(TAGS))

# SNAPSHOT=false produces a real goreleaser release (used by release.yml);
# the default (true) produces a local snapshot build into dist/.
SNAPSHOT ?= true

.PHONY: all clean test lint lint-golangci lint-gosec lint-vuln arch lint-hadolint lint-checkmake lint-markdownlint build e2e container-image mutation

## all is the default target; runs the full quality suite (lint + test).
all: lint test

## clean removes build and test artifacts.
clean:
	rm -rf dist coverage.out mcp-netbox-linux-amd64 mcp-netbox-linux-arm64

## test runs the unit suite with the race detector and enforces the >=95% coverage gate.
test:
	$(GO) test -race -coverprofile=coverage.out -count=1 ./...
	@COVERAGE=$$($(GO) tool cover -func=coverage.out | grep '^total:' | awk '{print $$3}' | sed 's/%//'); \
	if awk "BEGIN {exit !($${COVERAGE} < $(COVERAGE_THRESHOLD))}"; then \
		echo "ERROR: coverage $${COVERAGE}% is below threshold of $(COVERAGE_THRESHOLD)%"; \
		exit 1; \
	fi; \
	echo "OK: coverage $${COVERAGE}% meets threshold of $(COVERAGE_THRESHOLD)%"

## lint runs the full static-analysis suite (golangci + gosec + govulncheck + arch
## + hadolint + checkmake + markdownlint).
lint: lint-golangci lint-gosec lint-vuln arch lint-hadolint lint-checkmake lint-markdownlint

## lint-golangci runs golangci-lint with the repo configuration.
lint-golangci:
	golangci-lint run --config .golangci.yml ./...

## lint-gosec runs the standalone Go security scanner (C05GO, gosec v2.30.0).
## gosec v2.29.0 could not read Go 1.27 export data (v5 > v4); v2.30.0 supports it.
lint-gosec:
	$(GO) run github.com/securego/gosec/v2/cmd/gosec@v2.30.0 -quiet ./...

## lint-vuln runs the Go vulnerability scanner (govulncheck).
lint-vuln:
	$(GO) run golang.org/x/vuln/cmd/govulncheck@v1.9.0 ./...

## arch runs the architecture dependency check.
arch:
	$(GO) run github.com/fe3dback/go-arch-lint@$(GOARCH_LINT_VERSION) check

## lint-hadolint lints the Dockerfile (appspec C08; conditional on a Dockerfile existing).
## Runs via a pinned hadolint Docker image; the base tag is already pinned (DL3006),
## so the unpinned ca-certificates apk is a justified-ignored DL3018 (see Dockerfile).
lint-hadolint:
	docker run --rm -i hadolint/hadolint:v2.17.0 < Dockerfile

## lint-checkmake validates the Makefile (appspec R10 make variant; conditional on a Makefile existing).
## checkmake is go-run at a pinned version (matches lint-gosec/lint-vuln/arch);
## config lives in checkmake.ini at the repo root.
lint-checkmake:
	$(GO) run github.com/checkmake/checkmake/cmd/checkmake@v0.3.2 Makefile

## lint-markdownlint lints the repository's Markdown docs (conditional on .md files existing).
## markdownlint-cli is npm-installed in CI at a pinned version; config in .markdownlint.json.
lint-markdownlint:
	markdownlint . --config .markdownlint.json

## build produces a unified dist/ artifact via goreleaser (snapshot by default;
## use `make build SNAPSHOT=false` for a real release).
build:
	goreleaser release --clean $(if $(filter false,$(SNAPSHOT)),,--snapshot)

## e2e runs the end-to-end NetBox integration test (requires Docker and
## MCP_NETBOX_E2E=1; see e2e/netbox_e2e_test.go).
e2e:
	MCP_NETBOX_E2E=1 $(GO) test -tags e2e ./e2e/...

## mutation runs the gremlins mutation-testing hard gate (C02/C08GO). CI binds
## to this target (R07/N31) instead of calling gremlins directly. Thresholds
## (efficacy / mutant-coverage) live in .gremlins.yaml at the repo root, NOT as
## --threshold-* CLI flags: a gremlins/viper bug binds float CLI flags as
## strings, so they are silently ignored by assess(). The config file is parsed
## as real floats and DOES gate the exit code. The positional must be "."
## (not "./...") — gremlins v0.6.0 does not expand "./...".
mutation:
	gremlins unleash .

## container-image builds the Docker image from the unified goreleaser dist/
## artifact. Usage:
##   make container-image                 # build only
##   make container-image push=true       # build and push
## Variables: IMAGE, TAGS (space/comma list), PLATFORMS.
container-image:
	cp dist/mcp-netbox_linux_amd64_v1/mcp-netbox mcp-netbox-linux-amd64
	cp dist/mcp-netbox_linux_arm64_v8.0/mcp-netbox mcp-netbox-linux-arm64
	docker buildx build --platform $(PLATFORMS) $(if $(filter true,$(push)),--push,) $(foreach t,$(TAGS_SPACE),-t $(t)) .
