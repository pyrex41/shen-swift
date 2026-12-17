"""Run the candidate's canonical suite in a disposable test directory."""
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

binary = Path(".build/release/shen-swift").resolve()
expected = int(os.environ["SHEN_SUITE_COUNTS"].split()[0])
with tempfile.TemporaryDirectory() as tmp:
    tests = Path(tmp) / "tests"
    shutil.copytree(Path(os.environ["BIFROST_KERNEL"]) / "tests", tests)
    result = subprocess.run([str(binary), "--stdlib", "script", "runme.shen"], cwd=tests,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            timeout=1800, text=True)
print(result.stdout[-2000:])
passed = re.findall(r"(?m)^passed \.\.\. (\d+)\s*$", result.stdout)
failed = re.findall(r"(?m)^failed \.\.\. (\d+)\s*$", result.stdout)
if (result.returncode or expected <= 0 or not passed or int(passed[-1]) != expected
        or len(passed) != len(failed) or any(map(int, failed))):
    raise SystemExit("missing or incomplete candidate suite")
