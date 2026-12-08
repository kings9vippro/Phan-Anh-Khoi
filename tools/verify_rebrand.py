#!/usr/bin/env python3
"""Regression tests for the actual repackaged IPA, not iOS runtime tests."""
import hashlib
import json
import plistlib
import struct
import sys
import zipfile
import zlib
from pathlib import Path

def require(condition, message):
    if not condition:
        raise ValueError(message)

def sha(data):
    return hashlib.sha256(data).hexdigest()

def verify_png(data, width, height):
    require(data[:8] == b"\x89PNG\r\n\x1a\n", "Bad PNG signature")
    pos, compressed, ended = 8, bytearray(), False
    while pos + 12 <= len(data):
        length, kind = struct.unpack_from(">I4s", data, pos)
        end = pos + 12 + length
        require(end <= len(data), "Truncated PNG chunk")
        payload = data[pos+8:end-4]
        require(zlib.crc32(kind + payload) & 0xffffffff == struct.unpack_from(">I", data, end-4)[0], "PNG CRC mismatch")
        if kind == b"IHDR":
            require(struct.unpack(">IIBBBBB", payload) == (width,height,8,2,0,0,0), "Unexpected icon format")
        elif kind == b"IDAT":
            compressed.extend(payload)
        elif kind == b"IEND":
            ended = True
            pos = end
            break
        pos = end
    require(ended and pos == len(data), "PNG end missing")
    raw = zlib.decompress(compressed)
    require(len(raw) == height*(1+3*width), "Unexpected icon pixel length")

def main(original, ipa, manifest_path):
    report = json.loads(Path(manifest_path).read_text())
    require(sha(Path(original).read_bytes()) == report["input_sha256"], "Original IPA changed")
    expected = {x["path"]:x for x in report["output_files"] if x["path"].startswith("Payload/")}
    with zipfile.ZipFile(original) as old, zipfile.ZipFile(ipa) as new:
        require(new.testzip() is None, "ZIP CRC failed")
        members = [n for n in new.namelist() if not n.endswith("/")]
        require(len(members) == len(set(members)), "Duplicate ZIP paths")
        require(set(members) == set(expected), "Manifest/archive file mismatch")
        for name in members:
            item = expected[name]
            data = new.read(name)
            require(len(data)==item["bytes"] and sha(data)==item["sha256"], "File integrity failure: "+name)
        infos = [n for n in members if n.count("/")==2 and n.startswith("Payload/") and n.endswith(".app/Info.plist")]
        require(len(infos)==1, "Expected exactly one top-level app")
        info_path = infos[0]
        base = info_path.rsplit("/",1)[0]+"/"
        info = plistlib.loads(new.read(info_path))
        old_info = plistlib.loads(old.read(info_path))
        require(info["CFBundleDisplayName"] == info["CFBundleName"] == "Phan Anh Khôi", "Brand name mismatch")
        require(info["CustomBuildDeveloper"] == "Nhà Phát Triển Phạm Anh Khôi", "Developer metadata mismatch")
        require(info["CFBundleIdentifier"] == "com.phamanhkhoi.music", "New bundle ID mismatch")
        require(report["original_bundle_identifier"] == old_info["CFBundleIdentifier"], "Original bundle ID mismatch")
        expected_info = dict(old_info)
        expected_info.update(CFBundleIdentifier="com.phamanhkhoi.music", CFBundleDisplayName="Phan Anh Khôi",
                             CFBundleName="Phan Anh Khôi", CustomBuildDeveloper="Nhà Phát Triển Phạm Anh Khôi")
        camera = old_info.get("NSCameraUsageDescription")
        if isinstance(camera, str) and camera.startswith("MilYan "):
            expected_info["NSCameraUsageDescription"] = "Phan Anh Khôi" + camera[len("MilYan"):]
        require(info == expected_info, "Unexpected metadata modification")
        expected_images = {n[len(base):] for n in old.namelist() if n.startswith(base)
                           and "/" not in n[len(base):] and n.endswith(".png")
                           and n[len(base):].startswith(("AppIcon", "MilYanLogo", "LaunchImage-"))}
        require({x["file"] for x in report["modified_images"]} == expected_images,
                "Image inventory mismatch")
        for key in ("CFBundleExecutable", "MinimumOSVersion", "UIBackgroundModes", "UIApplicationSceneManifest"):
            require(info.get(key)==old_info.get(key), "Changed runtime configuration: "+key)
        require(new.read(base+info["CFBundleExecutable"])==old.read(base+info["CFBundleExecutable"]), "Executable modified")
        old_members = {n for n in old.namelist() if n.startswith("Payload/") and not n.endswith("/")}
        new_members = set(members)
        def stale(n):
            return "/_CodeSignature/" in n or n.endswith("/embedded.mobileprovision")
        allowed_removed = {n for n in old_members if stale(n)}
        require(old_members - new_members <= allowed_removed, "Original resource removed")
        require(new_members - old_members <= {base+"CustomBuildCredits.txt"}, "Unexpected added resource")
        mutable = {info_path, base+"CustomBuildCredits.txt"}
        mutable.update(base+x["file"] for x in report["modified_images"])
        mutable.update(base+x["file"] for x in report["localized_names"] if x["status"]=="updated")
        for n in (old_members & new_members) - mutable:
            require(new.read(n)==old.read(n), "Unapproved resource changed: "+n)
        credits = new.read(base+"CustomBuildCredits.txt").decode("utf-8")
        require(all(x in credits for x in ("Nhà Phát Triển Phạm Anh Khôi","MilanVu","Minhhozhang","Mochy Music")), "Credits missing")
        require(not any("/_CodeSignature/" in n or n.endswith("/embedded.mobileprovision") for n in members), "Stale signing data")
        require(bool(report["modified_images"]), "No modified icons")
        for icon in report["modified_images"]:
            verify_png(new.read(base+icon["file"]),icon["width"],icon["height"])
        exe = new.read(base+info["CFBundleExecutable"])
        print(json.dumps({"archive_integrity":"pass","unchanged_executable_and_frameworks":"pass","icons_verified":len(report["modified_images"]),"developer_metadata":"pass","bundle_id_metadata":"pass","bundle_id_runtime_verified":False,"original_credits_preserved":"pass","embedded_credit_strings":{s:exe.count(s.encode("utf-8")) for s in ("MilanVu","Minhhozhang","Credit và giấy phép")},"runtime_ui_test":"not run","runtime_rust_integration":False,"signed":False},ensure_ascii=False,indent=2))

if __name__=="__main__":
    main(*sys.argv[1:])
