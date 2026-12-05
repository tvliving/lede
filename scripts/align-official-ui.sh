#!/bin/bash
# 对齐官方机型 UI：单一首页（回落标准 LuCI 概览）+ 中文网络向导 + iStore 中文
#
# 移植自 tvliving/Kwrt 的「对齐官方机型」方案（commit 3b2dfe0f 及后续全机型推广），
# 在 Kwrt 上已通过 tr3000-512 编译验证。适配 lede 全机型：
#   - lede 源码树直接调用 scripts/quickstart-fix.sh 会给 quickstart 首页加回
#     title/order（_("首页"), 1），造成「两个首页 / 第二个英文」；本脚本去掉该
#     title/order，让登录首页回落标准 LuCI 概览，同时保留 admin/network_guide 向导入口。
#   - quickstart 的 vue_lang() 依赖 quickstart_vue_lang 词条/lmo 是否加载，缺包回退 en；
#     这里固定 zh-cn，网络向导中文。
#   - iStore 界面中文：调用本仓库 fix-istore-lang.sh（幂等，已带着 zh* -> zh-cn 回退）。
#
# 幂等且安全：未 vendor quickstart（无网络向导）的机型跳过首页/向导改动，只处理 iStore 中文。
# 用法：bash scripts/align-official-ui.sh [源码根目录，默认当前目录]
set -e
root="${1:-.}"
root="$(cd "$root" && pwd)"   # 归一化绝对路径：B 类机型传入 openwrt/，cd 后再传相对路径会错
cd "$root"

CTRL=package/luci-app-quickstart/luasrc/controller/quickstart.lua
if [ -f "$CTRL" ]; then
  echo "== 对齐官方机型：单一首页 + 中文网络向导 =="
  # 1) 首页去重：移除 quickstart 注册的重复「首页」菜单项（title/order），
  #    首页落地回到 LuCI 标准概览；admin/network_guide 入口保留，网络向导仍在。
  #    兼容无 title / _("Home") / _("首页") 三种写法。
  sed -i 's|entry({"admin", "quickstart"}, template("quickstart/home"), _("首页"), 1).leaf = true|entry({"admin", "quickstart"}, template("quickstart/home")).leaf = true|' "$CTRL"
  sed -i 's|entry({"admin", "quickstart"}, template("quickstart/home"), _("Home"), 1).leaf = true|entry({"admin", "quickstart"}, template("quickstart/home")).leaf = true|' "$CTRL"
  grep -q 'entry({"admin", "quickstart"}, template("quickstart/home")).leaf = true' "$CTRL" \
    || { echo "::error::首页去重未生效（controller entry 写法异常）"; exit 1; }
  # 2) 向导语言固定 zh-cn：vue_lang() 原本 i18n.translate("quickstart_vue_lang")，
  #    缺语言包就回退 en；中文固件直接固定 zh-cn。
  sed -i 's|local lang = i18n.translate("quickstart_vue_lang")|local lang = "zh-cn"|' "$CTRL"
  grep -q 'local lang = "zh-cn"' "$CTRL" \
    || { echo "::error::向导语言未固定为 zh-cn（controller 写法异常）"; exit 1; }
  echo "[ok] 单一首页 + 中文网络向导已对齐官方机型"
else
  echo "[skip] 未 vendor quickstart（标准 LuCI 首页机型），跳过首页/向导改动"
fi

# 3) iStore 界面中文：调用本仓库幂等脚本（zh* -> zh-cn 回退）
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/fix-istore-lang.sh" ]; then
  bash "$HERE/fix-istore-lang.sh" "$root"
else
  echo "::warning::未找到 fix-istore-lang.sh，iStore 语言未处理"
fi
echo "✔ 单一首页 + 中文向导 + iStore 中文已对齐官方机型"
