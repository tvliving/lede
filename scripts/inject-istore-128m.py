#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
给 >=128M 闪存机型注入 iStore 软件中心五件套（幂等）。

用法：
    python3 scripts/inject-istore-128m.py [源码根目录，默认 .]

判定规则：
  · IMAGE_SIZE >= 128m  → 注入
  · 没有 IMAGE_SIZE（eMMC / SD / UBI 大容量机型）→ 注入
  · IMAGE_SIZE < 128m 或命中 EXCLUDE 黑名单 → 跳过（小分区装不下 iStore）
  · 已存在的包不重复添加

注入内容（Device define 块末尾）：
  DEVICE_PACKAGES += luci-app-store taskd luci-lib-taskd luci-lib-xterm xz-utils
"""
import glob
import os
import re
import sys

PKGS = ["luci-app-store", "taskd", "luci-lib-taskd", "luci-lib-xterm", "xz-utils"]
MIN_KB = 128 * 1024

# 实测/官方 dts 分区不足（rootfs 装不下 iStore ~15MB）的机型
EXCLUDE = {
    'cetron_ct3003', 'cmcc_a10', 'cudy_tr3000-v1', 'h3c_magic-nx30-pro',
    'nokia_ea0326gmp', 'tenbay_wr3000k', 'mediatek_mt7986a-rfb',
    'mediatek_mt7986b-rfb', 'ruijie_rg-x60-pro', 'xiaomi_redmi-router-ax6000-stock',
}

DEFINE_RE = re.compile(r'^define Device/([A-Za-z0-9_.\-]+)\s*$')
ENDEF_RE = re.compile(r'^endef\s*$')
SIZE_RE = re.compile(r'IMAGE_SIZE\s*:?=\s*(\S+)')


def size_to_kb(v):
    m = re.match(r'\s*(\d+(?:\.\d+)?)\s*([kKmMgG])', v or '')
    if not m:
        return None
    return int(float(m.group(1)) * {'k': 1, 'm': 1024, 'g': 1024 * 1024}[m.group(2).lower()])


def inject(path):
    raw = open(path, encoding='utf-8', errors='replace').read()
    lines = raw.splitlines()
    out = []
    i = 0
    done, skipped = [], []
    cur = None
    blk = []
    while i < len(lines):
        m = DEFINE_RE.match(lines[i])
        if not m:
            out.append(lines[i])
            i += 1
            continue
        cur = m.group(1)
        blk = [lines[i]]
        i += 1
        while i < len(lines) and not ENDEF_RE.match(lines[i]):
            blk.append(lines[i])
            i += 1
        if i < len(lines):
            blk.append(lines[i])  # endef
            i += 1
        body = '\n'.join(blk)
        sz = None
        for sm in SIZE_RE.finditer(body):
            v = size_to_kb(sm.group(1))
            if v is not None:
                sz = v
                break
        if cur in EXCLUDE or (sz is not None and sz < MIN_KB):
            skipped.append(cur)
            out.extend(blk)
            continue
        # 只补缺失的包，避免重复
        have = set(re.findall(r'(?:^|\s)([A-Za-z0-9_.\-]+)(?=\s|$)', body))
        need = [p for p in PKGS if p not in have]
        if need:
            # 插在 endef 前
            insert_at = len(blk) - 1 if ENDEF_RE.match(blk[-1]) else len(blk)
            blk[insert_at:insert_at] = ['  DEVICE_PACKAGES += ' + ' '.join(need)]
            done.append(cur)
        else:
            done.append(cur)
        out.extend(blk)
    new = '\n'.join(out) + ('\n' if raw.endswith('\n') else '')
    if new != raw:
        open(path, 'w', encoding='utf-8', newline='\n').write(new)
    return done, skipped


def main():
    root = sys.argv[1] if len(sys.argv) > 1 else '.'
    mks = sorted(glob.glob(os.path.join(root, 'target/linux/*/image/*.mk')))
    total_done, total_skip = set(), set()
    for p in mks:
        d, s = inject(p)
        total_done.update(d)
        total_skip.update(s)
    print('[istore-128m] 扫描 %d 个 mk，覆盖 %d 台机型（注入/已齐备 %d，跳过 %d）'
          % (len(mks), len(total_done) + len(total_skip), len(total_done), len(total_skip)))
    if total_skip:
        print('[istore-128m] 跳过小闪存: ' + ' '.join(sorted(total_skip)))


if __name__ == '__main__':
    main()
