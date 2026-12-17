"""Prepare verified upstream inputs in the temporary Bifrost checkout."""
import os
from pathlib import Path

v = os.environ["SHEN_KERNEL"]
src = Path(os.environ["BIFROST_KERNEL"])
sha = os.environ["BIFROST_SHA256"]
if (src / "VERSION").read_text().strip() != v:
    raise SystemExit("kernel version mismatch")

def edit(name, old, new):
    path = Path(name)
    text = path.read_text()
    if text.count(old) != 1:
        raise SystemExit(f"review changed anchor in {name}: {old}")
    path.write_text(text.replace(old, new))

import shutil
dest = Path("Sources/ShenSwift/klambda") / v
shutil.copytree(src / "klambda", dest)
shutil.copy2(src / "LICENSE.txt", dest)
boot = "Sources/ShenSwift/Boot.swift"
anchor = 'public static let supportedKernels = ['
edit(boot, anchor, anchor + f'"{v}", ')
anchor = 'PINS="'
edit("scripts/sync-kernel.sh", anchor, anchor + f'{v} {sha}\n')
