#!/bin/bash
# =============================================================================
# tvliving/lede 全仓统一界面 / 软件中心 / WiFi 校验入口（单点维护）
# -----------------------------------------------------------------------------
# 在源码根目录执行，或在任意位置传入源码根目录：
#   bash scripts/lede-ui.sh prepare [源码根目录]                # feeds install 之后
#   bash scripts/lede-ui.sh force   [源码根目录] [.config]      # make defconfig 之后
#   bash scripts/lede-ui.sh verify  [源码根目录] [.config] [bin目录]  # 产物出炉后
#
# 统一落地 5 项要求：
#   1. iStore 市场（中文包 + 强制中文）
#   2. Quickstart 首页：首次登录直达，内置中文网络向导与 iStore 入口
#   3. >=128M 闪存机型注入 luci-app-store + taskd + luci-lib-taskd +
#      luci-lib-xterm + xz-utils（按 DEVICE_PACKAGES，小闪存不撑爆）
#   4. MT798x WiFi 保障：强制校验 mt76 驱动、wpad 与无线固件
#   5. iStore 放入左侧菜单栏（admin/istore 顶层入口）
# =============================================================================
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CMD="${1:-}"
ARG2="${2:-.}"
case "$ARG2" in
  *.config|*/.config) ROOT="."; CFG="$ARG2"; BIN="${3:-}" ;;
  *) ROOT="$(cd "$ARG2" && pwd)"; CFG="${3:-$ROOT/.config}"; BIN="${4:-}" ;;
esac
cd "$ROOT"
log() { echo "[lede-ui] $*"; }
die() { echo "::error::[lede-ui] $*"; exit 1; }

# -----------------------------------------------------------------------------
# 1) vendor iStore + Quickstart 六件套（feeds 缺失时从 kiddin9/op-packages 稀疏拉取）
# -----------------------------------------------------------------------------
vendor_pkgs() {
  local need=() p
  for p in luci-app-store luci-app-quickstart quickstart taskd luci-lib-taskd luci-lib-xterm; do
    [ -f "package/$p/Makefile" ] || [ -d "feeds/luci/applications/$p" ] || need+=("$p")
  done
  [ "${#need[@]}" -eq 0 ] && { log "iStore/Quickstart 包已齐备"; return 0; }
  log "vendor 缺失包: ${need[*]}"
  local cache=".lede-ui-vendor"
  if [ ! -d "$cache/.git" ]; then
    rm -rf "$cache"
    git clone -q --depth 1 --filter=blob:none --sparse \
      https://github.com/kiddin9/op-packages.git "$cache"
  fi
  (cd "$cache" && git sparse-checkout set "${need[@]}")
  for p in "${need[@]}"; do
    if [ -d "$cache/$p" ]; then
      rm -rf "package/$p"
      cp -a "$cache/$p" "package/$p"
    fi
  done
  for p in "${need[@]}"; do
    [ -f "package/$p/Makefile" ] || die "iStore 包缺失: $p"
  done
}

# -----------------------------------------------------------------------------
# 2) iStore：去架构约束 + 提到左侧一级菜单 + 中文界面
# -----------------------------------------------------------------------------
patch_store() {
  local mf="package/luci-app-store/Makefile"
  local ctrl="package/luci-app-store/luasrc/controller/store.lua"
  [ -f "$mf" ] || { log "[skip] 树内无 luci-app-store，跳过"; return 0; }
  sed -i 's/@(x86_64||aarch64) //g' "$mf"
  if grep -q '@(x86_64||aarch64)' "$mf"; then
    die "luci-app-store 架构约束未清除"
  fi
  if [ -f "$ctrl" ]; then
    python3 - "$ctrl" <<'PY'
import io, sys
p = sys.argv[1]
s = io.open(p, encoding='utf-8').read()
old = 'entry({"admin", "services", "store"}, call("redirect_index"), _("iStore"), 31).dependent = true'
new = ('-- 左侧一级菜单：iStore 软件中心（原 服务->iStore 项保留为隐藏兼容入口）\n'
       '    entry({"admin", "istore"}, call("redirect_index"), _("iStore 软件中心"), 5).dependent = true\n'
       '    entry({"admin", "services", "store"}, call("redirect_index")).dependent = true')
if 'entry({"admin", "istore"}' not in s:
    if old in s:
        s = s.replace(old, new, 1)
    else:
        s = s.replace('function index()', 'function index()\n    ' + new, 1)
io.open(p, 'w', encoding='utf-8', newline='\n').write(s)
PY
    grep -q 'entry({"admin", "istore"}' "$ctrl" || die "iStore 左侧菜单入口未生效"
    log "iStore 已放到左侧一级菜单（admin/istore）"
  fi
  if [ -f "$HERE/fix-istore-lang.sh" ]; then
    bash "$HERE/fix-istore-lang.sh" "$ROOT"
  fi
}

# -----------------------------------------------------------------------------
# 3) Quickstart 首页：首次登录直达 + 中文网络向导 + iStore 入口
# -----------------------------------------------------------------------------
patch_quickstart() {
  local ctrl="package/luci-app-quickstart/luasrc/controller/quickstart.lua"
  [ -f "$ctrl" ] || { log "[skip] 未 vendor luci-app-quickstart，回落标准 LuCI 首页"; return 0; }
  bash "$HERE/quickstart-fix.sh" "$ROOT"
  python3 - "$ctrl" <<'PY'
import io, sys
p = sys.argv[1]
s = io.open(p, encoding='utf-8').read()
# 中文向导固定 zh-cn（缺 lmo 时不再回退英文）
s = s.replace('local lang = i18n.translate("quickstart_vue_lang")', 'local lang = "zh-cn"')
# 首页模板里补 iStore 入口（若模板存在且尚未包含 istore 链接）
import glob
for tpl in glob.glob('package/luci-app-quickstart/**/home.htm', recursive=True):
    t = io.open(tpl, encoding='utf-8', errors='replace').read()
    if 'istore' in t.lower():
        continue
    link = ('<div class="qs-card"><a href="<%=luci.dispatcher.build_url(\'admin/istore\')%>">'
            '<i class="fa fa-shopping-bag"></i><span>iStore 软件中心</span></a></div>')
    if '</body>' in t:
        t = t.replace('</body>', link + '\n</body>', 1)
    else:
        t += '\n' + link + '\n'
    io.open(tpl, 'w', encoding='utf-8', newline='\n').write(t)
    print('[lede-ui] Quickstart 首页已补 iStore 入口: ' + tpl)
io.open(p, 'w', encoding='utf-8', newline='\n').write(s)
PY
  grep -q 'template("quickstart/home"), _("首页"), 1' "$ctrl" \
    || die "Quickstart 首页 entry 未生效"
  grep -q 'local lang = "zh-cn"' "$ctrl" || die "Quickstart 中文向导未固定"
  log "Quickstart 已设为首次登录默认首页（中文向导 + iStore 入口）"
}

# -----------------------------------------------------------------------------
# 4) 强制中文 + 守护进程自启 + 无线首启兜底
# -----------------------------------------------------------------------------
write_defaults() {
  mkdir -p "$ROOT/files/etc/uci-defaults"
  cat > "$ROOT/files/etc/uci-defaults/zzz-lede-ui-defaults" <<'EOF'
#!/bin/sh
# 全仓统一首启：简体中文 + taskd / quickstart 自启（快速首次登录直达 Quickstart）
uci -q batch <<-EOT
	set luci.main.lang='zh_cn'
	set luci.main.mediaurlbase='/luci-static/vantage'
	commit luci
EOT
[ -x /etc/init.d/taskd ] && { /etc/init.d/taskd enable; /etc/init.d/taskd start >/dev/null 2>&1 || true; }
[ -x /etc/init.d/quickstart ] && { /etc/init.d/quickstart enable; /etc/init.d/quickstart start >/dev/null 2>&1 || true; }
exit 0
EOF
  cat > "$ROOT/files/etc/uci-defaults/zzz-wifi-enable" <<'EOF'
#!/bin/sh
if [ -x /sbin/wifi ]; then
	if ! uci -q show wireless | grep -q '=wifi-device'; then
		/sbin/wifi config >/dev/null 2>&1 || true
	fi
	for _wifidev in $(uci -q show wireless 2>/dev/null | sed -n 's/^wireless\.\([^.]*\)\.disabled=.*/\1/p'); do
		uci -q set "wireless.${_wifidev}.disabled=0"
	done
	uci -q changes wireless >/dev/null 2>&1 && uci -q commit wireless
fi
exit 0
EOF
  chmod 755 "$ROOT/files/etc/uci-defaults/zzz-lede-ui-defaults" \
            "$ROOT/files/etc/uci-defaults/zzz-wifi-enable"
  log "已写入强制中文 / taskd+quickstart 自启 / 无线兜底 uci-defaults"
}

# -----------------------------------------------------------------------------
# 5) >=128M 机型注入 iStore 五件套
# -----------------------------------------------------------------------------
inject_128m() {
  python3 "$HERE/inject-istore-128m.py" "$ROOT"
}

cmd_prepare() {
  vendor_pkgs
  patch_store
  patch_quickstart
  write_defaults
  inject_128m
  log "prepare 完成"
}

cmd_force() {
  [ -f "$CFG" ] || { log "[skip] $CFG 不存在，跳过 force"; return 0; }
  for p in luci luci-base luci-compat luci-i18n-base-zh-cn \
           luci-app-quickstart quickstart luci-app-store \
           taskd luci-lib-taskd luci-lib-xterm xz-utils wpad-openssl; do
    if grep -qE "^CONFIG_PACKAGE_${p}=[ym]$" "$CFG"; then
      continue
    fi
    # 只补 Kconfig 真正存在的符号，避免被 defconfig 静默丢弃后误报
    if [ -f tmp/.config-package.in ] && \
       grep -qE "^[[:space:]]*config PACKAGE_${p}$" tmp/.config-package.in; then
      echo "CONFIG_PACKAGE_${p}=y" >> "$CFG"
    fi
  done
  grep -qE '^CONFIG_LUCI_LANG_zh_Hans=y$' "$CFG" || echo "CONFIG_LUCI_LANG_zh_Hans=y" >> "$CFG"
  if [ -f tmp/.config-package.in ]; then
    awk '/^[[:space:]]*config PACKAGE_luci-i18n-.+-zh-cn$/{print "CONFIG_"$2"=y"}' \
      tmp/.config-package.in >> "$CFG"
  fi
  echo "CONFIG_PACKAGE_luci-i18n-base-zh-cn=y" >> "$CFG"
  make defconfig >/dev/null
  # 诊断类 workflow 可能只做 checkout + defconfig 而不装 feeds，此时 Kconfig 里
  # 根本不存在 luci-i18n-base-zh-cn，make defconfig 会静默丢弃该符号；
  # 仅在 feeds 已安装（Kconfig 存在该符号）时做强制中文断言，避免误伤诊断流程。
  if [ -f tmp/.config-package.in ] && \
     grep -qE '^[[:space:]]*config PACKAGE_luci-i18n-base-zh-cn$' tmp/.config-package.in; then
    grep -qE '^CONFIG_PACKAGE_luci-i18n-base-zh-cn=y$' "$CFG" || die "简体中文语言包未生效"
  else
    log "::warning::feeds 未安装（无 luci-i18n-base-zh-cn Kconfig），跳过中文语言包断言"
  fi
  grep -qE '^CONFIG_LUCI_LANG_zh_Hans=y$' "$CFG" || die "LUCI_LANG_zh_Hans 未生效"
  log "force 完成（中文 + Quickstart + iStore 依赖已收敛）"
}

# -----------------------------------------------------------------------------
# 6) MT798x WiFi 硬校验：.config + 产物 manifest 双保险
# -----------------------------------------------------------------------------
check_mt798x_wifi() {
  local cfg="$1" bindir="$2" is_mt798x=0
  [ -f "$cfg" ] || { log "[skip] .config 不存在，跳过 MT798x WiFi 校验"; return 0; }
  if grep -qE '^CONFIG_TARGET_(mediatek_filogic|mediatek_mt7981|mediatek_mt7986|mediatek_mt7988)=y$' "$cfg"; then
    is_mt798x=1
  fi
  [ "$is_mt798x" -eq 1 ] || return 0
  log "MT798x WiFi 强制校验（.config + manifest）"
  local drv=0 fw=0 wpad=0
  grep -qE '^CONFIG_PACKAGE_(kmod-mt7915e|kmod-mt7996e|kmod-mt7992|kmod-mt7990|kmod-mt7988)=(y|m)$' "$cfg" && drv=1
  grep -qE '^CONFIG_PACKAGE_(kmod-mt7981-firmware|kmod-mt7986-firmware|mt7981-wo-firmware|mt7986-wo-firmware|kmod-mt7992-firmware)=(y|m)$' "$cfg" && fw=1
  grep -qE '^CONFIG_PACKAGE_(wpad-basic-mbedtls|wpad-basic-openssl|wpad-openssl|wpad-wolfssl|wpad-mbedtls|hostapd)=(y|m)$' "$cfg" && wpad=1
  [ "$drv" -eq 1 ] || die "MT798x 缺 mt76 驱动（kmod-mt7915e/mt7996e/mt7992 均无），刷机后无无线"
  [ "$wpad" -eq 1 ] || die "MT798x 缺 wpad/hostapd，WiFi 无法启用"
  [ "$fw" -eq 1 ] || log "::warning::.config 未显式见无线固件包（将由 DEVICE_PACKAGES 注入，稍后按 manifest 复核）"

  if [ -n "$bindir" ] && [ -d "$bindir" ]; then
    local mans; mans=$(find "$bindir" -name '*.manifest' 2>/dev/null | head -5)
    if [ -n "$mans" ]; then
      local m_ok=0 m_wpad=0 m_fw=0 m
      for m in $mans; do
        grep -qE '^(kmod-mt7915e|kmod-mt7996e|kmod-mt7992|kmod-mt7990|kmod-mt7988)[[:space:]]' "$m" && m_ok=1
        grep -qE '^(wpad[^[:space:]]*|hostapd)[[:space:]]' "$m" && m_wpad=1
        grep -qE '^(kmod-mt7981-firmware|kmod-mt7986-firmware|mt7981-wo-firmware|mt7986-wo-firmware|mt7981-rom-patch|mt7986-rom-patch)[[:space:]]' "$m" && m_fw=1
      done
      [ "$m_ok" -eq 1 ] || die "产物 manifest 缺 mt76 驱动（kmod-mt7915e/mt7996e），编译绿但没无线"
      [ "$m_wpad" -eq 1 ] || die "产物 manifest 缺 wpad/hostapd，WiFi 无法启用"
      [ "$m_fw" -eq 1 ] || die "产物 manifest 缺 MT798x 无线固件，WiFi 无法启用"
      log "✔ manifest 确认 mt76 驱动 + wpad + 无线固件全部进镜像"
    else
      log "::warning::$bindir 下未找到 .manifest，只完成 .config 侧 WiFi 校验"
    fi
  fi
}

cmd_verify() {
  [ -f "$CFG" ] || { log "[skip] $CFG 不存在，跳过 verify"; return 0; }
  grep -qE '^CONFIG_LUCI_LANG_zh_Hans=y$' "$CFG" || die "强制中文未生效（LUCI_LANG_zh_Hans）"
  grep -qE '^CONFIG_PACKAGE_luci-i18n-base-zh-cn=y$' "$CFG" || die "中文基础语言包未生效"
  [ -f "$ROOT/files/etc/uci-defaults/zzz-lede-ui-defaults" ] || die "中文/首页 uci-defaults 缺失"
  ctrl="$ROOT/package/luci-app-quickstart/luasrc/controller/quickstart.lua"
  if [ -f "$ctrl" ]; then
    grep -q 'template("quickstart/home"), _("首页"), 1' "$ctrl" || die "Quickstart 首页 entry 未生效"
    grep -q 'local lang = "zh-cn"' "$ctrl" || die "Quickstart 中文向导未固定"
  fi
  store="$ROOT/package/luci-app-store/luasrc/controller/store.lua"
  if [ -f "$store" ]; then
    grep -q 'entry({"admin", "istore"}' "$store" || die "iStore 左侧菜单入口未生效"
  fi
  check_mt798x_wifi "$CFG" "$BIN"
  log "verify 完成"
}

case "$CMD" in
  prepare) cmd_prepare ;;
  force)   cmd_force ;;
  verify)  cmd_verify ;;
  *) echo "用法: $0 {prepare|force|verify} [源码根目录] [.config] [bin目录]" >&2; exit 2 ;;
esac
