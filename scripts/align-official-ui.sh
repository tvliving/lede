#!/bin/bash
# 全仓统一 UI 入口（兼容旧调用名 align-official-ui.sh）
# -----------------------------------------------------------------------------
# 2026-12-29 更新：不再把首页回落标准 LuCI 概览，统一改为
#   Quickstart 首页（首次登录直达 + 中文网络向导 + iStore 入口）
#   + iStore 左侧一级菜单 + 强制中文 + >=128M 五件套注入
# 全部逻辑单点维护在 scripts/lede-ui.sh。
#
# 用法：bash scripts/align-official-ui.sh [源码根目录，默认当前目录]
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "${1:-.}" && pwd)"
exec bash "$HERE/lede-ui.sh" prepare "$root"
