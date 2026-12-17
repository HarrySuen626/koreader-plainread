from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED
import hashlib
import re

root = Path(__file__).resolve().parents[1]
plugin = root / "plainread.koplugin"
meta = (plugin / "_meta.lua").read_text(encoding="utf-8")
version = re.search(r'version\s*=\s*"(\d+\.\d+\.\d+)"', meta).group(1)
dist = root / "dist"
dist.mkdir(exist_ok=True)
archive = dist / f"plainread-v{version}.zip"
names = ["_meta.lua", "main.lua", "plainread_language.lua",
         "plainread_prefs.lua", "plainread_transport.lua", "plainread_sentence.lua"]
with ZipFile(archive, "w", ZIP_DEFLATED) as z:
    for name in names:
        z.write(plugin / name, "plainread.koplugin/" + name)
with ZipFile(archive) as z:
    assert z.testzip() is None
    assert z.namelist() == ["plainread.koplugin/" + n for n in names]
print(archive.name, hashlib.sha256(archive.read_bytes()).hexdigest())
