#!/usr/bin/env python3
"""Inspect and rebrand a compiled iOS app. Does not modify executable code."""
import argparse
import hashlib
import json
import math
from pathlib import Path, PurePosixPath
import plistlib
import shutil
import stat
import struct
import zipfile
import zlib

NAME = "Phan Anh Khôi"
DEVELOPER = "Nhà Phát Triển Phạm Anh Khôi"
BUNDLE_ID = "com.phamanhkhoi.music"

def digest(p):
    with p.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

def unpack(archive, root):
    root.mkdir(parents=True, exist_ok=False)
    with zipfile.ZipFile(archive) as z:
        seen = set()
        for i in z.infolist():
            rel = PurePosixPath(i.filename)
            if not rel.parts or rel.is_absolute() or ".." in rel.parts or "\\" in i.filename:
                raise ValueError(f"Unsafe archive entry: {i.filename}")
            if rel in seen:
                raise ValueError(f"Duplicate archive entry: {i.filename}")
            seen.add(rel)
            mode = i.external_attr >> 16
            if stat.S_IFMT(mode) not in (0, stat.S_IFREG, stat.S_IFDIR):
                raise ValueError(f"Unexpected special entry: {i.filename}")
            if stat.S_IFMT(mode) == stat.S_IFDIR and not i.is_dir():
                raise ValueError(f"Directory entry missing slash: {i.filename}")
            p = root.joinpath(*rel.parts)
            if i.is_dir():
                p.mkdir(parents=True, exist_ok=True)
            else:
                p.parent.mkdir(parents=True, exist_ok=True)
                with z.open(i) as src, p.open("wb") as dst:
                    shutil.copyfileobj(src, dst)
                p.chmod((mode & 0o777) or 0o644)
    apps = [p for p in (root / "Payload").glob("*.app") if p.is_dir()]
    if len(apps) != 1:
        raise ValueError("Expected one top-level app")
    return apps[0]

def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)

def logo(width, height):
    # Original monochrome mark: play triangle inside a circular sound-wave ring.
    # Supersampling keeps small home-screen icons legible.
    def rgb(x, y):
        radius = math.hypot(x, y)
        bg = int(12 + 15 * (1 - min(1, radius)))
        ring = abs(radius - 0.35) < 0.026
        triangle = -0.13 <= x <= 0.22 and abs(y) <= (0.22 - x) * 0.65
        wave = any(abs(x - xx) < 0.012 and abs(y) < hh
                   for xx, hh in [(-0.47, 0.08), (-0.53, 0.13), (0.47, 0.08), (0.53, 0.13)])
        return (245, 245, 245) if ring or triangle or wave else (bg, bg, bg)
    rows = bytearray()
    scale = min(width, height) / 2
    for iy in range(height):
        rows.append(0)
        for ix in range(width):
            values = [rgb((ix + (sx+.5)/3 - width/2)/scale,
                          (iy + (sy+.5)/3 - height/2)/scale)
                      for sy in range(3) for sx in range(3)]
            rows.extend(sum(v[c] for v in values)//9 for c in range(3))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width,height,8,2,0,0,0))
            + chunk(b"IDAT", zlib.compress(rows,9)) + chunk(b"IEND",b""))

def launch_logo(width, height):
    # Use the same mark as the home icon, centered on an opaque dark canvas.
    side = min(width, height) // 3
    png = logo(side, side)
    # logo() emits exactly one IDAT chunk after IHDR, with filter 0.
    length = struct.unpack_from(">I", png, 33)[0]
    pixels = zlib.decompress(png[41:41+length])
    x0, y0 = (width-side)//2, (height-side)//2
    background = bytes((12,12,12))
    rows = bytearray()
    for y in range(height):
        rows.append(0)
        if y0 <= y < y0+side:
            start = (y-y0)*(1+3*side)+1
            rows.extend(background*x0)
            rows.extend(pixels[start:start+3*side])
            rows.extend(background*(width-x0-side))
        else:
            rows.extend(background*width)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR",struct.pack(">IIBBBBB",width,height,8,2,0,0,0))
            + chunk(b"IDAT",zlib.compress(rows,9)) + chunk(b"IEND",b""))

def rebrand(app):
    info_path = app / "Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    executable = info["CFBundleExecutable"]
    if not isinstance(executable, str) or executable in ("", ".", "..") or Path(executable).name != executable or "\\" in executable:
        raise ValueError("Invalid CFBundleExecutable")
    exe = app / executable
    if not exe.is_file():
        raise ValueError("CFBundleExecutable not found")
    exe.chmod(exe.stat().st_mode | 0o111)
    old_hash = digest(exe)
    old_name = info.get("CFBundleDisplayName", info.get("CFBundleName"))
    original_bundle_id = info["CFBundleIdentifier"]
    info["CFBundleIdentifier"] = BUNDLE_ID
    info["CFBundleDisplayName"] = NAME
    info["CFBundleName"] = NAME
    # Metadata for this derivative; the existing UIKit screen does not consume it.
    info["CustomBuildDeveloper"] = DEVELOPER
    camera = info.get("NSCameraUsageDescription")
    if isinstance(camera, str) and camera.startswith("MilYan "):
        info["NSCameraUsageDescription"] = NAME + camera[len("MilYan"):]
    (app / "CustomBuildCredits.txt").write_text(
        DEVELOPER + " — bản tùy chỉnh\n" +
        "Dự án iOS gốc: MilYan — MilanVu, Minhhozhang.\n" +
        "Dự án nền tảng: Mochy Music — realidkroo.\n", encoding="utf-8")
    info_path.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY, sort_keys=False))
    changed = []
    for p in sorted(app.glob("*.png")):
        if not (p.name.startswith("AppIcon") or p.name.startswith("MilYanLogo") or p.name.startswith("LaunchImage-")):
            continue
        data = p.read_bytes()
        if not data.startswith(b"\x89PNG\r\n\x1a\n"):
            raise ValueError(f"Invalid PNG signature: {p}")
        # Some Apple PNGs have CgBI before IHDR; parse chunks rather than assume offset.
        pos = 8
        while pos + 12 <= len(data):
            length, kind = struct.unpack(">I4s", data[pos:pos+8])
            if pos + 12 + length > len(data):
                raise ValueError(f"Truncated PNG chunk: {p}")
            if kind == b"IHDR":
                if length != 13:
                    raise ValueError(f"Invalid PNG header: {p}")
                w,h = struct.unpack(">II", data[pos+8:pos+16])
                if not (0 < w <= 4096 and 0 < h <= 4096 and w*h <= 4_000_000):
                    raise ValueError(f"Invalid icon dimensions: {p}")
                p.write_bytes(launch_logo(w,h) if p.name.startswith("LaunchImage-") else logo(w,h))
                changed.append({"file":p.name,"width":w,"height":h})
                break
            pos += length+12
        else:
            raise ValueError(f"No PNG IHDR: {p}")
    localized = []
    for p in sorted(app.glob("*.lproj/InfoPlist.strings")):
        # Binary/XML property lists can be edited losslessly at the key level.
        # Text .strings are left unchanged and reported, not blindly rewritten.
        try:
            vals = plistlib.loads(p.read_bytes())
        except Exception:
            localized.append({"file":str(p.relative_to(app)),"status":"unchanged: text strings"})
            continue
        if not isinstance(vals,dict):
            continue
        for key in ("CFBundleDisplayName","CFBundleName"):
            if key in vals:
                vals[key] = NAME
        p.write_bytes(plistlib.dumps(vals,fmt=plistlib.FMT_BINARY,sort_keys=False))
        localized.append({"file":str(p.relative_to(app)),"status":"updated"})
    for p in list(app.rglob("_CodeSignature")):
        if p.is_dir():
            shutil.rmtree(p)
    for p in app.rglob("embedded.mobileprovision"):
        p.unlink()
    if digest(exe) != old_hash:
        raise ValueError("Executable unexpectedly changed")
    return {"original_name":old_name,"display_name":NAME,
            "original_bundle_identifier":original_bundle_id,
            "bundle_identifier":info.get("CFBundleIdentifier"),
            "bundle_id_runtime_verified":False,
            "minimum_ios":info.get("MinimumOSVersion"),
            "executable":exe.name,"executable_sha256":old_hash,
            "modified_images":changed,"localized_names":localized,
            "custom_build_developer":DEVELOPER,
            "credits_screen_updated":False,
            "runtime_modified":False,"signing":"not signed"}

def main():
    ap=argparse.ArgumentParser()
    ap.add_argument("ipa",type=Path)
    ap.add_argument("out",type=Path)
    args=ap.parse_args()
    app=unpack(args.ipa,args.out)
    original=[{"path":str(p.relative_to(args.out)),"bytes":p.stat().st_size,
               "sha256":digest(p)} for p in sorted(args.out.rglob("*")) if p.is_file()]
    report=rebrand(app)
    report["input_sha256"]=digest(args.ipa)
    report["original_files"]=original
    report["output_files"]=[{"path":str(p.relative_to(args.out)),"bytes":p.stat().st_size,
               "sha256":digest(p)} for p in sorted(args.out.rglob("*")) if p.is_file()]
    (args.out/"manifest.json").write_text(json.dumps(report,ensure_ascii=False,indent=2)+"\n")
    print(json.dumps({k:v for k,v in report.items() if k not in ("original_files","output_files")},ensure_ascii=False,indent=2))
if __name__=="__main__":
    main()
