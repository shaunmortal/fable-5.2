"""Prints how much of JarvisCore the last `swift test --enable-code-coverage` run covered."""
import json
import sys

files = json.load(open(sys.argv[1]))["data"][0]["files"]
total = covered = 0
for file in files:
    if "/Sources/JarvisCore/" in file["filename"]:
        lines = file["summary"]["lines"]
        total += lines["count"]
        covered += lines["covered"]
        print(f"{lines['percent']:6.1f}%  {file['filename'].split('/')[-1]}")
print(f"{100 * covered / total:6.1f}%  all {total} lines")
