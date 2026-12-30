TARGET := iphone:clang:latest:15.0
ARCHS := arm64
FINALPACKAGE := 1
KEEP_LOGOS_INTERMEDIATES := 1

# version.txt at the repo root is the one version. Theos stamps PACKAGE_VERSION
# into the .deb (control has no Version line); a pre-release hyphen becomes a
# tilde so dpkg sorts 1.0.0~beta.2 before 1.0.0.
CD_VERSION := $(or $(shell cat ../version.txt 2>/dev/null),0.0.0)
PACKAGE_VERSION := $(subst -,~,$(CD_VERSION))

include $(THEOS)/makefiles/common.mk

TWEAK_NAME := Cordz

# Astral plugin runtime: Pluto 0.14.0 (MIT), fetched pinned + checksummed by
# scripts/fetch-pluto.sh into vendor/pluto, never vendored into the repo.
# Only the core interpreter + safe libraries compile in. The interpreter
# mains (lua.cpp, luac.cpp) and the libraries that reach outside the sandbox
# (io, os, http, socket, ffi, wasm) are excluded; CDAstralStubs.cpp provides
# empty luaopen_* symbols so linit.cpp still links, and the runtime never
# opens those libraries. Soup networking/process sources are excluded too.
# Build with CORDZ_NO_PLUTO=1 to skip Pluto entirely (plugin import and
# Diagnostics still work; plugins report the runtime as unavailable).
PLUTO_DIR := vendor/pluto/src
ifeq ($(CORDZ_NO_PLUTO),1)
PLUTO_FILES :=
PLUTO_CFLAGS := -DCORDZ_NO_PLUTO=1
else
PLUTO_EXCLUDE := lua.cpp luac.cpp liolib.cpp loslib.cpp lhttplib.cpp \
	lsocketlib.cpp lffi.cpp lwasmlib.cpp
PLUTO_FILES := $(filter-out $(addprefix $(PLUTO_DIR)/,$(PLUTO_EXCLUDE)), \
	$(wildcard $(PLUTO_DIR)/*.cpp))
SOUP_DIR := $(PLUTO_DIR)/vendor/Soup/soup
SOUP_EXCLUDE := Process.cpp ProcessHandle.cpp SharedLibrary.cpp Server.cpp \
	Socket.cpp SocketAddr.cpp SocketTlsEncrypter.cpp SocketTlsHandshaker.cpp \
	HttpRequest.cpp HttpRequestTask.cpp ResolveIpAddrTask.cpp TrustStore.cpp \
	X509Certchain.cpp X509Certificate.cpp X509RelativeDistinguishedName.cpp \
	MacAddr.cpp CpuInfo.cpp ffi.cpp ffi_call_win_x64.cpp wasm.cpp \
	dnsHttpResolver.cpp dnsOsResolver.cpp dnsRawResolver.cpp \
	dnsSmartResolver.cpp dnsUdpResolver.cpp netAdaptor.cpp netConfig.cpp \
	netConnectTask.cpp netStatus.cpp
PLUTO_FILES += $(filter-out $(addprefix $(SOUP_DIR)/,$(SOUP_EXCLUDE)), \
	$(wildcard $(SOUP_DIR)/*.cpp))
# -std=c++17 lives only in Cordz_CCFLAGS below: PLUTO_CFLAGS flows into
# Cordz_CFLAGS, which also compiles the pure Objective-C .m files, and
# clang rejects a C++ standard flag there.
PLUTO_CFLAGS := -DCORDZ_HAS_PLUTO=1 -I$(PLUTO_DIR)
endif

Cordz_FILES := $(shell find Sources -name '*.m' -o -name '*.mm' -o -name '*.x' | sort) $(PLUTO_FILES)
Cordz_CFLAGS := -fobjc-arc -ISources $(PLUTO_CFLAGS)
Cordz_CCFLAGS := -std=c++17
Cordz_FRAMEWORKS := UIKit QuartzCore UniformTypeIdentifiers AVFoundation AVKit MediaPlayer Security
Cordz_LIBRARIES := z c++ sqlite3
# Runtime swizzling instead of Substrate so the dylib has no extra
# dependency inside the IPA.
Cordz_LOGOS_DEFAULT_GENERATOR := internal

include $(THEOS_MAKE_PATH)/tweak.mk
