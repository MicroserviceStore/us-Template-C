# Deepest static stack of main, from GCC -fcallgraph-info=su files.
# External functions have no byte count and add nothing.
# Prints FAIL when main is absent, UNBOUNDED when a frame is dynamic
# or the call graph recurses.

import re
import sys

FRAME_RE = re.compile(r"(\d+) bytes \(([^)]*)\)")
QUOTED_RE = {
    "title": re.compile(r'title: "([^"]*)"'),
    "sourcename": re.compile(r'sourcename: "([^"]*)"'),
    "targetname": re.compile(r'targetname: "([^"]*)"'),
}


def quoted(line, key):
    match = QUOTED_RE[key].search(line)
    if match is None:
        return ""
    return match.group(1)


def main():
    frames = {}
    dynamic = set()
    edges = {}
    seen = set()

    for path in sys.argv[1:]:
        with open(path, "r") as handle:
            for raw in handle:
                line = raw.replace("\r", "")
                if line.lstrip().startswith("node:"):
                    frame = FRAME_RE.search(line)
                    if frame is None:
                        continue
                    name = quoted(line, "title")
                    frames[name] = int(frame.group(1))
                    qual = frame.group(2)
                    if "dynamic" in qual and "bounded" not in qual:
                        dynamic.add(name)
                elif line.lstrip().startswith("edge:"):
                    src = quoted(line, "sourcename")
                    dst = quoted(line, "targetname")
                    if src == "" or dst == "":
                        continue
                    key = (src, dst)
                    if key in seen:
                        continue
                    seen.add(key)
                    edges.setdefault(src, []).append(dst)

    if "main" not in frames:
        print("FAIL")
        return

    active = set()
    unbounded = {"value": False}

    def walk(fn):
        if fn in active:
            unbounded["value"] = True
            return 0
        if fn not in frames:
            return 0
        if fn in dynamic:
            unbounded["value"] = True
            return 0
        active.add(fn)
        top = frames[fn]
        for child in edges.get(fn, []):
            below = walk(child)
            if child in frames and frames[fn] + below > top:
                top = frames[fn] + below
        active.remove(fn)
        return top

    depth = walk("main")
    if unbounded["value"]:
        print("UNBOUNDED")
    else:
        print(depth)


if __name__ == "__main__":
    main()
