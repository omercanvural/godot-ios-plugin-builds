#!/usr/bin/env python3
"""Unpacks the iOS plugins from a "Build iOS plugins" workflow log.

    gh run view <run id> --log > run.log
    python3 tools/release/ios_plugins_from_log.py run.log [ios/plugins]

Takes the base64 between BEGIN-IOS-PLUGINS and END-IOS-PLUGINS (each log
line starts with the job, step and a time stamp), checks it is a gzip tar
and unpacks it into the folder (default ios/plugins), replacing the
plugins it holds.
"""
import base64
import io
import os
import re
import shutil
import sys
import tarfile

log_path = sys.argv[1]
dest = sys.argv[2] if len(sys.argv) > 2 else "ios/plugins"
lines, inside = [], False
for raw in open(log_path, encoding="utf-8", errors="replace"):
    text = re.sub(r"^.*?\d{4}-\d\d-\d\dT[\d:.]+Z ?", "", raw.rstrip("\n"))
    if text.strip() == "BEGIN-IOS-PLUGINS":
        inside, lines = True, []
    elif text.strip() == "END-IOS-PLUGINS":
        inside = False
    elif inside:
        lines.append(text.strip())
data = base64.b64decode("".join(lines))
archive = tarfile.open(fileobj=io.BytesIO(data), mode="r:gz")
names = archive.getnames()
for name in names:
    if name.startswith("/") or ".." in name.split("/"):
        sys.exit("unsafe path in archive: " + name)
for name in sorted({n.split("/")[1] for n in names if n.count("/") >= 1 and n.split("/")[1].endswith(".xcframework")}):
    shutil.rmtree(os.path.join(dest, name), ignore_errors=True)
archive.extractall(dest)
print("unpacked %d bytes, %d entries into %s" % (len(data), len(names), dest))
