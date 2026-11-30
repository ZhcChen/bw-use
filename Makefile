# bw-use 仓库编排入口。命令按模块分组：desktop-macos.*、brand.*（api.*、admin.* 随模块开工补充）。
# 产物与 DerivedData 统一放 .artifacts/<模块>/（已 gitignore）。

ROOT_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
SWIFT ?= swift
XCODEBUILD ?= xcodebuild

.DEFAULT_GOAL := help

.PHONY: help
help: ## 列出可用命令
	@grep -E '^[a-zA-Z0-9_.-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-30s\033[0m %s\n", $$1, $$2}'

# macOS 原生客户端（SwiftUI，desktop-macos/）。
# - 业务代码在本地包 desktop-macos/Package.swift，App target「BwUse」在 BwUseMac.xcodeproj。
# - Debug：Bundle ID org.nsngc.bw-use.dev，数据与正式版分开；Release：org.nsngc.bw-use，通用二进制。
# - 当前为 ad-hoc 签名，Developer ID 签名与公证另行处理。
DESKTOP_MACOS_DIR := $(ROOT_DIR)/desktop-macos
DESKTOP_MACOS_PROJECT := $(DESKTOP_MACOS_DIR)/BwUseMac.xcodeproj
DESKTOP_MACOS_SCHEME := BwUse
DESKTOP_MACOS_DERIVED_DATA := $(ROOT_DIR)/.artifacts/desktop-macos/DerivedData
DESKTOP_MACOS_DEBUG_APP := $(DESKTOP_MACOS_DERIVED_DATA)/Build/Products/Debug/BwUse.app
DESKTOP_MACOS_RELEASE_APP := $(DESKTOP_MACOS_DERIVED_DATA)/Build/Products/Release/BwUse.app
DESKTOP_MACOS_XCODEBUILD_FLAGS ?= -quiet

.PHONY: desktop-macos.test desktop-macos.build desktop-macos.build.release desktop-macos.run

desktop-macos.test: ## macOS 客户端单元测试（swift test）
	@cd "$(DESKTOP_MACOS_DIR)" && $(SWIFT) test

desktop-macos.build: ## macOS 客户端 Debug 构建（本机架构，.dev Bundle ID）
	@$(XCODEBUILD) $(DESKTOP_MACOS_XCODEBUILD_FLAGS) -project "$(DESKTOP_MACOS_PROJECT)" -scheme "$(DESKTOP_MACOS_SCHEME)" \
		-configuration Debug -destination 'platform=macOS,arch=$(shell uname -m)' -derivedDataPath "$(DESKTOP_MACOS_DERIVED_DATA)" build
	@echo "[desktop-macos] Debug 产物：$(DESKTOP_MACOS_DEBUG_APP)"

desktop-macos.build.release: ## macOS 客户端 Release 通用二进制（ad-hoc 签名，未公证）
	@$(XCODEBUILD) $(DESKTOP_MACOS_XCODEBUILD_FLAGS) -project "$(DESKTOP_MACOS_PROJECT)" -scheme "$(DESKTOP_MACOS_SCHEME)" \
		-configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$(DESKTOP_MACOS_DERIVED_DATA)" build
	@lipo -info "$(DESKTOP_MACOS_RELEASE_APP)/Contents/MacOS/BwUse"
	@echo "[desktop-macos] Release 产物：$(DESKTOP_MACOS_RELEASE_APP)"

desktop-macos.run: desktop-macos.build ## 构建 Debug 并启动；BW_USE_DATA_DIR=<目录> 可指定隔离数据目录
	@if [ -n "$(BW_USE_DATA_DIR)" ]; then open --env BW_USE_DATA_DIR="$(BW_USE_DATA_DIR)" "$(DESKTOP_MACOS_DEBUG_APP)"; \
	else open "$(DESKTOP_MACOS_DEBUG_APP)"; fi

# 品牌素材（brand/）：SVG 源文件在 brand/logo/，导出产物写进各客户端并随客户端提交。
BRAND_DIR := $(ROOT_DIR)/brand

.PHONY: brand.export.macos

brand.export.macos: ## 用 brand/logo/app-icon.svg 重新生成 macOS 应用图标
	@$(SWIFT) "$(BRAND_DIR)/scripts/export.swift" macos "$(DESKTOP_MACOS_DIR)/App/Assets.xcassets/AppIcon.appiconset"
