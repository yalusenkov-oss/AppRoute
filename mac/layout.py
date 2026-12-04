#!/usr/bin/env python3
"""Writes the .DS_Store that makes Finder show a disk image as an installer:  layout.py /Volumes/AppRoute"""
import ctypes, plistlib, struct, sys
volume = sys.argv[1]
WINDOW, ICONS = (640, 440), {"AppRoute.app": (170, 185), "Программы": (470, 185), "Инструкция.txt": (320, 330)}

def alias(path):
    cs = ctypes.CDLL("/System/Library/Frameworks/CoreServices.framework/CoreServices")
    ref, handle = ctypes.create_string_buffer(80), ctypes.POINTER(ctypes.c_void_p)()
    cs.GetAliasSize.argtypes, cs.GetAliasSize.restype = [ctypes.c_void_p], ctypes.c_long
    assert cs.FSPathMakeRef(path.encode(), ref, None) == 0 and cs.FSNewAlias(None, ref, ctypes.byref(handle)) == 0
    return ctypes.string_at(handle[0], cs.GetAliasSize(handle))

def blob(data): return b"blob" + struct.pack(">I", len(data)) + data
def plist(d): return blob(plistlib.dumps(d, fmt=plistlib.FMT_BINARY))

window = dict(WindowBounds="{{200, 200}, {%d, %d}}" % (WINDOW[0], WINDOW[1] + 32), ShowSidebar=False, ContainerShowSidebar=False,
              ShowToolbar=False, ShowStatusBar=False, ShowPathbar=False, ShowTabView=False)
view = dict(viewOptionsVersion=1, backgroundType=2, backgroundImageAlias=alias(volume + "/.background.png"),
            backgroundColorRed=1.0, backgroundColorGreen=1.0, backgroundColorBlue=1.0, gridOffsetX=0.0, gridOffsetY=0.0, gridSpacing=100.0,
            arrangeBy="none", showIconPreview=False, showItemInfo=False, labelOnBottom=True, textSize=13.0, iconSize=104.0)
records = [(".", b"bwsp", plist(window)), (".", b"icvp", plist(view)), (".", b"vSrn", b"long" + struct.pack(">I", 1))]
records += [(n, b"Iloc", blob(struct.pack(">IIII", x, y, 0xFFFFFFFF, 0xFFFF0000))) for n, (x, y) in ICONS.items()]
records.sort(key=lambda r: (r[0].lower(), r[1]))

leaf = struct.pack(">II", 0, len(records))
for name, kind, value in records:
    leaf += struct.pack(">I", len(name)) + name.encode("utf-16-be") + kind + value

# The file is a heap of power-of-two blocks: header, B-tree description, block table, one leaf.
size = 13
assert len(leaf) <= 1 << size
table = struct.pack(">II", 3, 0) + struct.pack(">256I", 0x800 | 11, 0x20 | 5, 0x2000 | size, *[0] * 253)
table += struct.pack(">I", 1) + b"\x04DSDB" + struct.pack(">I", 1)
free = {6: 0x40, 7: 0x80, 8: 0x100, 9: 0x200, 10: 0x400, 12: 0x1000, **{n: 1 << n for n in range(14, 31)}}
for n in range(32): table += struct.pack(">II", 1, free[n]) if n in free else struct.pack(">I", 0)
heap = bytearray(0x4000)
heap[0:32] = b"Bud1" + struct.pack(">III", 0x800, 0x800, 0x800) + bytes.fromhex("0000100c000000870000200b00000000")
heap[0x20:0x34] = struct.pack(">IIIII", 2, 0, len(records), 1, 0x1000)
heap[0x800:0x800 + len(table)] = table
heap[0x2000:0x2000 + len(leaf)] = leaf
open(volume + "/.DS_Store", "wb").write(struct.pack(">I", 1) + heap)
