#!/usr/bin/env python3
"""Carry macOS preferences between Macs (used by migrate.sh and migrate-in.sh).

  export   <settings.txt> <outdir>   old Mac: write one plist per domain, filtered
  apply    <outdir>                  new Mac: merge each into the current values
  snapshot <settings.txt> <outdir>   save this Mac's settings into the repo (osx/settings),
                                     as XML, without personal traces, for fresh setups

Merging is key by key: the old Mac's value wins, keys only on the new Mac stay.
"""
import fnmatch
import os
import plistlib
import subprocess
import sys


def parse(settings_path):
    for raw in open(settings_path):
        line = raw.split("#", 1)[0].split()
        if not line:
            continue
        host = line[0] == "-currentHost"
        if host:
            line = line[1:]
        domain, filters = line[0], line[1:]
        yield host, domain, [f[1:] for f in filters if f[0] == "+"], [f[1:] for f in filters if f[0] == "-"]


def defaults(host, *args, data=None):
    cmd = ["defaults"] + (["-currentHost"] if host else []) + list(args)
    return subprocess.run(cmd, input=data, capture_output=True)


def read_domain(host, domain):
    r = defaults(host, "export", domain, "-")
    if r.returncode != 0 or not r.stdout.strip():
        return {}
    try:
        return plistlib.loads(r.stdout)
    except Exception:
        return {}


# Bookkeeping macOS writes into these domains, not settings: never carried.
ALWAYS_SKIP = ["*analytics*", "*Analytics*", "LastHeartbeat*", "LastPeriodic*", "last-selection*",
               "last-analytics-stamp", "*LastShown*", "NSWindow Frame*"]


def matches(key, patterns):
    return any(fnmatch.fnmatchcase(key, p) for p in patterns)


def filename(host, domain):
    return ("currentHost." if host else "") + domain + ".plist"


def export(settings_path, outdir):
    os.makedirs(outdir, exist_ok=True)
    for host, domain, only, skip in parse(settings_path):
        values = read_domain(host, domain)
        if only:
            values = {k: v for k, v in values.items() if matches(k, only)}
        values = {k: v for k, v in values.items() if not matches(k, skip + ALWAYS_SKIP)}
        if values:
            with open(os.path.join(outdir, filename(host, domain)), "wb") as f:
                plistlib.dump(values, f, fmt=plistlib.FMT_BINARY)
            print("  %-55s %3d setting(s)" % (("-currentHost " if host else "") + domain, len(values)))


# The repo is public: a snapshot leaves out binary values (bookmarks, file
# references) and traces of recent use.
SNAPSHOT_SKIP = ["*Recent*", "*recent*", "*LastRootDirectory*", "BulkRename*", "BulkLast*", "NSNav*",
                 "*Bookmark*", "*LastChange*", "*Heartbeat*", "location-last"]


def snapshot(settings_path, outdir):
    os.makedirs(outdir, exist_ok=True)
    for old in os.listdir(outdir):
        if old.endswith(".plist"):
            os.remove(os.path.join(outdir, old))
    for host, domain, only, skip in parse(settings_path):
        values = read_domain(host, domain)
        if only:
            values = {k: v for k, v in values.items() if matches(k, only)}
        values = {k: v for k, v in values.items()
                  if not matches(k, skip + ALWAYS_SKIP + SNAPSHOT_SKIP) and not isinstance(v, (bytes, bytearray))}
        if values:
            with open(os.path.join(outdir, filename(host, domain)), "wb") as f:
                plistlib.dump(values, f, fmt=plistlib.FMT_XML, sort_keys=True)
            print("  %-55s %3d setting(s)" % (("-currentHost " if host else "") + domain, len(values)))


def apply(outdir):
    for name in sorted(os.listdir(outdir)):
        if not name.endswith(".plist"):
            continue
        host = name.startswith("currentHost.")
        domain = name[len("currentHost."):] if host else name
        domain = domain[: -len(".plist")]
        with open(os.path.join(outdir, name), "rb") as f:
            old = plistlib.load(f)
        merged = read_domain(host, domain)
        changed = sum(1 for k, v in old.items() if merged.get(k) != v)
        merged.update(old)
        r = defaults(host, "import", domain, "-", data=plistlib.dumps(merged, fmt=plistlib.FMT_BINARY))
        status = "ok" if r.returncode == 0 else "FAILED: " + r.stderr.decode(errors="replace").strip()
        print("  %-55s %3d changed  %s" % (("-currentHost " if host else "") + domain, changed, status))


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "export":
        export(sys.argv[2], sys.argv[3])
    elif len(sys.argv) == 4 and sys.argv[1] == "snapshot":
        snapshot(sys.argv[2], sys.argv[3])
    elif len(sys.argv) == 3 and sys.argv[1] == "apply":
        apply(sys.argv[2])
    else:
        sys.exit(__doc__)
