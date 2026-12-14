#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

core_version="$(sed -n 's/.*public static let version = "\(.*\)"/\1/p' Sources/UPCore/UPCore.swift)"
project_version="$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' Apps/UParallelsDesktop/project.yml)"

if [[ -z "$core_version" || -z "$project_version" ]]; then
    echo "无法读取版本号：UPCore.version='$core_version' MARKETING_VERSION='$project_version'" >&2
    exit 1
fi

if [[ "$core_version" != "$project_version" ]]; then
    echo "版本号不一致：UPCore=$core_version，project.yml=$project_version" >&2
    echo "两处必须同步修改。" >&2
    exit 1
fi

echo "版本一致：$core_version"
