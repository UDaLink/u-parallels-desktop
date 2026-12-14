# SPDX-License-Identifier: Apache-2.0

SHELL := /bin/bash

APP_DIR := Apps/UParallelsDesktop
PROJECT := $(APP_DIR)/UParallelsDesktop.xcodeproj
SCHEME := UParallelsDesktop
BUILD_DIR := build
CONFIG ?= Release
FORMAT_PATHS := Sources Tests $(APP_DIR)/Sources

.PHONY: help project build test lint format app cli tools integration bench ci version-check clean

help:
	@printf "U Parallels Desktop\n\n"
	@printf "  make project   由 project.yml 生成 Xcode 工程\n"
	@printf "  make build     编译 Swift Package\n"
	@printf "  make test      运行单元测试\n"
	@printf "  make lint      swift-format 严格检查\n"
	@printf "  make format    自动格式化\n"
	@printf "  make app       构建 .app（ad-hoc 签名）\n"
	@printf "  make cli       构建 build/bin/upd\n"
	@printf "  make tools     构建 U Tools 安装镜像（M2 起）\n"
	@printf "  make integration  真机集成测试（M3 起）\n"
	@printf "  make bench     性能基线（M5 起）\n"
	@printf "  make ci        本地跑全部检查\n"
	@printf "  make clean     清理构建产物\n"

project:
	cd $(APP_DIR) && xcodegen generate

build:
	swift build

test:
	swift test

lint:
	xcrun swift-format lint --strict --recursive --configuration .swift-format $(FORMAT_PATHS)

format:
	xcrun swift-format format --in-place --recursive --configuration .swift-format $(FORMAT_PATHS)

app:
	@test -d $(PROJECT) || { echo "缺少工程文件，先运行 make project"; exit 1; }
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration $(CONFIG) \
		-derivedDataPath $(BUILD_DIR)/DerivedData \
		CONFIGURATION_BUILD_DIR=$(CURDIR)/$(BUILD_DIR)/app \
		build
	@printf "\n应用：%s/app/U Parallels Desktop.app\n" "$(BUILD_DIR)"

cli:
	swift build -c release --product upd
	@mkdir -p $(BUILD_DIR)/bin
	cp "$$(swift build -c release --product upd --show-bin-path)/upd" $(BUILD_DIR)/bin/upd
	@printf "\n命令行：%s/bin/upd\n" "$(BUILD_DIR)"

tools:
	scripts/build-tools-iso.sh

integration:
	scripts/integration.sh

bench:
	scripts/bench.sh

version-check:
	scripts/check-version.sh

ci: version-check build test lint app
	@printf "\nCI 检查通过。\n"

clean:
	swift package clean
	rm -rf $(BUILD_DIR) .build
