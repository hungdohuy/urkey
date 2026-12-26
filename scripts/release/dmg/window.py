#!/usr/bin/env python3
"""Writes the look of the Mac download's window: a .DS_Store at the root of a mounted, writable disk image.

usage: window.py <volume>     (it holds UrKey.app, Applications and .background/background.tiff)

macOS keeps a folder's window size, icon size, icon positions and background picture in that file. Finder can write it
too, but only by opening the window on someone's screen. This needs no package from the internet and no permission.
The format is Apple's buddy-allocated B-tree; ours has a single page. macOS itself makes the references to the picture.
"""
import ctypes
import plistlib
import struct
import sys
from pathlib import Path

# Points. The background picture (background.svg) is drawn for exactly these.
WIDTH, HEIGHT, TITLE_BAR = 720, 460, 28
ICON, TEXT = 160, 14
POSITIONS = {"UrKey.app": (190, 232), "Applications": (530, 232)}
PAGE = 4096


def references(picture: Path) -> tuple[bytes, bytes]:
    """The picture as an alias record (what `icvp` holds) and as a bookmark (what newer systems read)."""
    core = ctypes.CDLL("/System/Library/Frameworks/CoreServices.framework/CoreServices")
    path = str(picture).encode()
    ref, alias = ctypes.create_string_buffer(80), ctypes.c_void_p()
    core.GetHandleSize.argtypes, core.GetHandleSize.restype = [ctypes.c_void_p], ctypes.c_long
    if core.FSPathMakeRef(path, ref, None) != 0 or core.FSNewAlias(None, ref, ctypes.byref(alias)) != 0:
        raise SystemExit("macOS made no alias of the background picture")
    alias_data = ctypes.string_at(ctypes.cast(alias, ctypes.POINTER(ctypes.c_void_p))[0], core.GetHandleSize(alias))

    pointer, size = ctypes.c_void_p, ctypes.c_long
    core.CFURLCreateFromFileSystemRepresentation.argtypes = [pointer, ctypes.c_char_p, size, ctypes.c_bool]
    core.CFURLCreateFromFileSystemRepresentation.restype = pointer
    core.CFURLCreateBookmarkData.argtypes = [pointer, pointer, ctypes.c_ulong, pointer, pointer, pointer]
    core.CFURLCreateBookmarkData.restype = pointer
    core.CFDataGetLength.argtypes, core.CFDataGetLength.restype = [pointer], size
    core.CFDataGetBytePtr.argtypes, core.CFDataGetBytePtr.restype = [pointer], pointer
    url = core.CFURLCreateFromFileSystemRepresentation(None, path, len(path), False)
    data = core.CFURLCreateBookmarkData(None, url, 0, None, None, None)
    if not data:
        raise SystemExit("macOS made no bookmark of the background picture")
    return alias_data, ctypes.string_at(core.CFDataGetBytePtr(data), core.CFDataGetLength(data))


def record(name: str, key: bytes, kind: bytes, value: bytes) -> bytes:
    return struct.pack(">I", len(name)) + name.encode("utf-16-be") + key + kind + value


def blob(name: str, key: bytes, value: bytes) -> bytes:
    return record(name, key, b"blob", struct.pack(">I", len(value)) + value)


def store(records: list[bytes]) -> bytes:
    """The records, already in order, as a .DS_Store file with one leaf page."""
    leaf = struct.pack(">II", 0, len(records)) + b"".join(records)
    if len(leaf) > PAGE:
        raise SystemExit("too much for one page")
    # Blocks (offset | log2 of the size): 0 this allocator's own, 1 the tree's header, 2 the page.
    blocks = [2048 | 11, 32 | 5, PAGE | 12]
    free = [[] for _ in range(32)]
    for power in (6, 7, 8, 9, 10, *range(13, 31)):
        free[power] = [1 << power]
    allocator = struct.pack(">II", len(blocks), 0) + struct.pack(">256I", *blocks, *[0] * (256 - len(blocks)))
    allocator += struct.pack(">I", 1) + b"\x04DSDB" + struct.pack(">I", 1)
    allocator += b"".join(struct.pack(f">I{len(f)}I", len(f), *f) for f in free)
    tree = struct.pack(">5I", 2, 0, len(records), 1, PAGE)
    header = b"Bud1" + struct.pack(">III", 2048, 2048, 2048) + bytes.fromhex("0000100c000000870000200b00000000")
    body = bytearray(2 * PAGE)
    for offset, part in ((0, header), (32, tree), (2048, allocator), (PAGE, leaf)):
        body[offset : offset + len(part)] = part
    return b"\0\0\0\1" + bytes(body)


def main() -> None:
    volume = Path(sys.argv[1])
    for name in POSITIONS:
        if not (volume / name).exists():
            raise SystemExit(f"{name} is not on the disk image")
    alias, bookmark = references(volume / ".background" / "background.tiff")
    window = {f"Show{part}": False for part in ("StatusBar", "TabView", "Toolbar", "Pathbar", "Sidebar")}
    window |= {
        "ContainerShowSidebar": False,
        "PreviewPaneVisibility": False,
        "WindowBounds": f"{{{{240, 180}}, {{{WIDTH}, {HEIGHT + TITLE_BAR}}}}}",
    }
    icons = {
        "viewOptionsVersion": 1,
        "arrangeBy": "none",
        "iconSize": float(ICON),
        "textSize": float(TEXT),
        "gridSpacing": 100.0,
        "gridOffsetX": 0.0,
        "gridOffsetY": 0.0,
        "labelOnBottom": True,
        "showIconPreview": True,
        "showItemInfo": False,
        "backgroundType": 2,
        "backgroundColorRed": 1.0,
        "backgroundColorGreen": 1.0,
        "backgroundColorBlue": 1.0,
        "backgroundImageAlias": alias,
    }
    binary = lambda value: plistlib.dumps(value, fmt=plistlib.FMT_BINARY)  # noqa: E731
    records = [
        blob(".", b"bwsp", binary(window)),
        record(".", b"icvl", b"type", b"icnv"),
        blob(".", b"icvp", binary(icons)),
        blob(".", b"pBBk", bookmark),
        record(".", b"vSrn", b"long", struct.pack(">I", 1)),
    ]
    for name, (x, y) in sorted(POSITIONS.items(), key=lambda item: item[0].lower()):
        records.append(blob(name, b"Iloc", struct.pack(">II", x, y) + b"\xff" * 6 + b"\0\0"))
    (volume / ".DS_Store").write_bytes(store(records))


main()
