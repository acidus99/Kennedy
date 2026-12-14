.DEFAULT_GOAL := deploy

-include Makefile.local

arch ?= arm64
inputs ?= $(HOME)/kennedy-capsule
kennedyProject ?= Server/Kennedy.Server.csproj
deployDir := deploy/macos

.PHONY: create deploy check-server

check-server:
	@test -n "$(server)" || { echo 'Set server in Makefile.local or pass server=HOST.' >&2; exit 1; }

create: check-server
	@echo "Setting up Kennedy on $(server)"
	@set -e; \
	remote=$$(ssh "$(server)" 'mktemp -d /private/tmp/kennedy-setup.XXXXXX'); \
	trap 'ssh "$(server)" "rm -rf -- $$remote"' EXIT; \
	scp -q "$(deployDir)/setup-deployment.sh" "$(deployDir)/purge.sh" "$(deployDir)/dev.gemi.kennedy.plist" "$(server):$$remote/"; \
	ssh -t -o LogLevel=ERROR "$(server)" "sudo /bin/sh $$remote/setup-deployment.sh $$remote/purge.sh $$remote/dev.gemi.kennedy.plist"

deploy: check-server
	@ssh "$(server)" 'test -w /var/kennedy/releases && test -w /var/kennedy/deploy || { echo "Run make create to set up the release directories." >&2; exit 1; }'
	@echo "Building Kennedy for osx-$(arch)"
	@set -e; \
	build=$$(mktemp -d /private/tmp/kennedy-build.XXXXXX); \
	trap 'rm -rf -- "$$build"' EXIT; \
	dotnet publish "$(kennedyProject)" -v quiet -c Release -r "osx-$(arch)" --self-contained true -o "$$build/bin"; \
	/bin/sh "$(deployDir)/stage-release.sh" "$(server)" "$$build" "$(inputs)"
