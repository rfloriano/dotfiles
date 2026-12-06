#!/usr/bin/env python3
"""Carry creation dates and Finder's "Date Added" between Macs.

Copying (rsync, tar, mv) keeps modification times but resets "Date Added" (what
Finder sorts Downloads by) and creation dates. Record them on the old Mac,
apply them on the new one after the copy:

  old Mac:  /usr/bin/python3 -I migrate-dates.py record ~/Downloads dates.tsv
  new Mac:  /usr/bin/python3 -I migrate-dates.py apply  ~/Downloads dates.tsv

The TSV has one line per path (relative to the folder), the date added and the
creation time (epoch seconds). apply sets both, never follows symlinks, leaves
contents and modification times alone, and skips paths that aren't there.
"""
import ctypes
import ctypes.util
import os
import struct
import sys

libc = ctypes.CDLL(ctypes.util.find_library("c"), use_errno=True)
ATTR_BIT_MAP_COUNT, ATTR_CMN_CRTIME, ATTR_CMN_ADDEDTIME, FSOPT_NOFOLLOW = 5, 0x200, 0x10000000, 0x1
SKIP = {".DS_Store", ".localized"}


class attrlist(ctypes.Structure):
    _fields_ = [("bitmapcount", ctypes.c_ushort), ("reserved", ctypes.c_uint16),
                ("commonattr", ctypes.c_uint32), ("volattr", ctypes.c_uint32), ("dirattr", ctypes.c_uint32),
                ("fileattr", ctypes.c_uint32), ("forkattr", ctypes.c_uint32)]


def added_time(path):
    al = attrlist(ATTR_BIT_MAP_COUNT, 0, ATTR_CMN_ADDEDTIME, 0, 0, 0, 0)
    buf = ctypes.create_string_buffer(64)
    if libc.getattrlist(path.encode(), ctypes.byref(al), buf, 64, FSOPT_NOFOLLOW) != 0:
        return ""
    if struct.unpack_from("=I", buf.raw)[0] < 20:   # length, then a packed timespec
        return ""
    return "%d.%09d" % struct.unpack_from("=qq", buf.raw, 4)


def timespec(epoch):
    sec = int(float(epoch))
    return struct.pack("=qq", sec, int(round((float(epoch) - sec) * 1e9)))


def set_dates(path, added, birth):
    bits, data = 0, b""
    if birth:                                        # bitmap order: CRTIME, then ADDEDTIME
        bits |= ATTR_CMN_CRTIME
        data += timespec(birth)
    if added:
        bits |= ATTR_CMN_ADDEDTIME
        data += timespec(added)
    if not bits:
        return True
    al = attrlist(ATTR_BIT_MAP_COUNT, 0, bits, 0, 0, 0, 0)
    buf = ctypes.create_string_buffer(data, len(data))
    return libc.setattrlist(path.encode(), ctypes.byref(al), buf, len(data), FSOPT_NOFOLLOW) == 0


def record(root, out_path):
    n = 0
    with open(out_path, "w", encoding="utf-8", errors="surrogateescape") as out:
        for dirpath, dirnames, filenames in os.walk(root):
            dirnames[:] = [d for d in dirnames if not os.path.islink(os.path.join(dirpath, d))]
            for name in dirnames + filenames:
                if name in SKIP:
                    continue
                p = os.path.join(dirpath, name)
                out.write("%s\t%s\t%.9f\n" % (os.path.relpath(p, root), added_time(p), os.lstat(p).st_birthtime))
                n += 1
    print("recorded %d paths" % n)


def apply(root, tsv_path):
    done = missing = failed = 0
    with open(tsv_path, encoding="utf-8", errors="surrogateescape") as tsv:
        for line in tsv:
            parts = line.rstrip("\n").split("\t")
            if len(parts) != 3:
                continue
            rel, added, birth = parts
            p = os.path.join(root, rel)
            if not os.path.lexists(p):
                missing += 1
                continue
            mtime = os.lstat(p).st_mtime_ns
            if set_dates(p, added, birth) and os.lstat(p).st_mtime_ns == mtime:
                done += 1
            else:
                failed += 1
                print("failed:", rel, file=sys.stderr)
    print("set: %d  not here: %d  failed: %d" % (done, missing, failed))
    return failed == 0


if __name__ == "__main__":
    if len(sys.argv) != 4 or sys.argv[1] not in ("record", "apply"):
        sys.exit(__doc__)
    folder = os.path.expanduser(sys.argv[2])
    if sys.argv[1] == "record":
        record(folder, sys.argv[3])
    else:
        sys.exit(0 if apply(folder, sys.argv[3]) else 1)
