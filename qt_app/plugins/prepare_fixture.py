"""Build an unchanged copied SDK example; all products stay in this binary tree."""
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import zipfile

sdk, output = map(Path, sys.argv[1:])
output.mkdir(parents=True, exist_ok=True)
copied = output / "sdk"
for area in ("include", "tools"):
    shutil.copytree(sdk / area, copied / area, dirs_exist_ok=True)
shutil.copytree(sdk / "examples" / "audio-gain", copied / "examples" / "audio-gain", dirs_exist_ok=True)
package = output / "audio-gain.fppplugin"
subprocess.run([sys.executable, str(copied / "tools" / "build_plugin.py"),
                "--output", str(package), "--emit-wasm", str(output / "audio-gain.wasm"), "--self-test"], check=True)
directory = "v_11111111-1111-4111-8111-111111111111"
root = output / "installation"
with zipfile.ZipFile(package) as archive:
    manifest = json.loads(archive.read("manifest.json"))
    destination = root / "packages" / directory
    destination.mkdir(parents=True, exist_ok=True)
    for name in ("manifest.json", manifest["module"]):
        target = destination / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(archive.read(name))
registry = {"format_version": 1, "plugins": [{"version": {"directory": directory,
            "manifest": manifest, "module_sha256": hashlib.sha256((destination / manifest["module"]).read_bytes()).hexdigest()},
            "enabled": True, "granted_permissions": []}]}
(root / "registry.json").write_text(json.dumps(registry), encoding="utf-8")
print("Real SDK audio-gain fixture installed at", root)
