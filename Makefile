NATIVE_TARGET:=$(shell rustup show | grep 'Default host: ' | sed 's/Default host: //')
EVENT_TITLE?=hack-a-polo
TARGET?=${NATIVE_TARGET}
PROFILE?=debug
CARGO_HACK_FEAT_ARGS:=--feature-powerset \
	--mutually-exclusive-features desktop,mobile \
	--mutually-exclusive-features desktop,web \
	--mutually-exclusive-features web,mobile

target-arg := --target ${TARGET}
dx-server-args := --no-default-features --features server_state_save --server ${target-arg}
dx-client-args := --no-default-features --web
dx-args:=@server ${dx-server-args} @client ${dx-client-args}
dist_p := target/dist
dx_c_p := target/dx
bin_ext := $(if $(findstring windows,${TARGET}),.exe,)

ifeq (${PROFILE},release)
profile-arg:=--release
endif

strict-check-targets := check clippy fmt-check
ifeq (${PROFILE},release)
strict-check-targets := check clippy fmt-check check-all clippy-all
endif

default: serve

prepare-assets:
	# `asset!()` needs this...
	test -e assets/tailwind.css || touch assets/tailwind.css 

serve:
	# NOTE: although quite unstable, you can experiment with adding `--hot-patch` if desired
	APOLLO_EVENT_TITLE=${EVENT_TITLE} dx serve ${dx-args}

serve-no-state:
	APOLLO_EVENT_TITLE=${EVENT_TITLE} dx serve --web

check: prepare-assets
	cargo check --all-targets
	cargo check -F server_state_save
	cargo check -F web --target wasm32-unknown-unknown

check-all: prepare-assets
	cargo hack check ${CARGO_HACK_FEAT_ARGS} --no-dev-deps ${target-arg} --verbose

check-ci: 
	actionlint -verbose .github/workflows/**.yml

clippy: prepare-assets
	cargo clippy --no-deps

clippy-all: prepare-assets
	cargo hack clippy ${CARGO_HACK_FEAT_ARGS} ${target-arg} --all-targets --no-deps --verbose

format fmt:
	dx fmt
	cargo fmt

fmt-check format-check:
	cargo fmt --all --check --verbose
	# WARN: makes changes even with --check
	# dx fmt --check --verbose || echo "dx fmt isn't quite stable yet, don't worry much about it"

strict-check: ${strict-check-targets}

bundle: prepare-assets
	rm -r ${dist_p} ${dx_c_p} || echo "deleting cache, would bloat otherwise"
	dx bundle --verbose --out-dir ${dist_p} ${profile-arg} ${dx-args}

	cp -r deploy/apollo-deploy.env deploy/deploy-systemd.sh ${dist_p}
	# rename `server` to include app name and optional extension
	mv ${dist_p}/server ${dist_p}/apollo-server${bin_ext} || echo "same file, not moving"
	# rename to include platform
	tar -C ${dist_p} -cvf ${dist_p}/apollo-web-${TARGET}.tar \
		apollo-server${bin_ext} \
		public/ \
		apollo-deploy.env deploy-systemd.sh

	tar -tf ${dist_p}/apollo-web-${TARGET}.tar

server-build:
	@echo 'probably `ulimit -n 1024`' # needed on my mac for sure
	# NOTE: think of this command as a reference
	cargo zigbuild --release --target x86_64-unknown-linux-musl --no-default-features --features server_state_save,web
	cp target/x86_64-unknown-linux-musl/release/apollo apollo-server-x86_64-linux-musl

clean:
	rm .*-apollo-sid.cookie || echo 'no sid-cookies to delete'
	rm apollo-state.cbor.encrypted || echo 'no default state-save to delete'
	rm assets/tailwind.css || echo 'no generated tailwind styles exists'
	cargo clean

help list:
	@echo "*serve* [TARGET=]: build, run and reload on changes"
	@echo "serve-no-state [TARGET=]: build, run and reload on changes, don't persist server state"
	@echo "check: quick check whether code would compile"
	@echo "check-all [TARGET=]: same, with all reasonable feature-combinations"
	@echo "check-ci: validate github actions"
	@echo "clippy: quick clippy checks"
	@echo "clippy-all: same, with all reasonable feature-combinations"
	@echo "format|fmt: format code (rsx macros as well)"
	@echo "fmt-check: verify formatting (hopefully without modifying files)"
	@echo "strict-check [TARGET=, PROFILE=debug|release]: checks from above, '*-all' only included if PROFILE=release"
	@echo "bundle [TARGET=, PROFILE=debug|release]: bundle apollo for the web"
	@echo "server-build: cross-compile server binary in release mode for x64-linux-musl"
	@echo "clean: clean target"
