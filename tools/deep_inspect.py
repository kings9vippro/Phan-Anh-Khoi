#!/usr/bin/env python3
"""Bounded static Mach-O inventory; no executable patching or runtime claims."""
import hashlib
import plistlib
import re
import struct
from pathlib import PurePosixPath
from verify_rebrand import require


def dependencies(data):
    require(len(data) >= 32 and data[:4] == b'\xcf\xfa\xed\xfe', 'Unsupported Mach-O header')
    require(struct.unpack_from('<I', data, 4)[0] == 0x100000c, 'Expected arm64 Mach-O')
    count, size = struct.unpack_from('<II', data, 16)
    end = 32+size
    require(end <= len(data), 'Truncated Mach-O commands')
    pos, linked, rpaths = 32, [], []
    kinds = {0xc: 'required', 0x80000018: 'weak', 0x8000001f: 'reexport', 0x20: 'lazy', 0x80000023: 'upward'}
    for _ in range(count):
        require(pos+8 <= end, 'Truncated Mach-O command')
        cmd, length = struct.unpack_from('<II', data, pos)
        require(length >= 8 and pos+length <= end, 'Invalid Mach-O command size')
        if cmd in kinds or cmd == 0x8000001c:
            minimum = 12 if cmd == 0x8000001c else 24
            require(length >= minimum, 'Truncated dylib/rpath command')
            off = struct.unpack_from('<I', data, pos+8)[0]
            require(minimum <= off < length, 'Invalid dylib/rpath string offset')
            raw = data[pos+off:pos+length]
            require(b'\0' in raw, 'Unterminated dylib/rpath string')
            name = raw.split(b'\0', 1)[0].decode('utf-8')
            if cmd == 0x8000001c:
                rpaths.append(name)
            else:
                linked.append({'name': name, 'kind': kinds[cmd]})
        pos += length
    require(pos == end, 'Mach-O command size mismatch')
    return {'dependencies': linked, 'rpaths': rpaths}


def inspect_archive(archive, base):
    members = sorted(n for n in archive.namelist() if not n.endswith('/'))
    require(len(members) == len(set(members)), 'Duplicate archive paths')
    inventory, binaries = [], []
    for name in members:
        rel = PurePosixPath(name)
        require(not rel.is_absolute() and '..' not in rel.parts and '\\' not in name, 'Unsafe archive path')
        data = archive.read(name)
        inventory.append({'path': name, 'bytes': len(data), 'sha256': hashlib.sha256(data).hexdigest()})
        if data[:4] == b'\xcf\xfa\xed\xfe':
            item = {'path': name, **dependencies(data)}
            for dep in item['dependencies']:
                target = dep['name']
                bundled = base+'Frameworks/'+target[len('@rpath/'):] if target.startswith('@rpath/') else None
                dep['location'] = ('bundled' if bundled in members else
                                   'system path; device availability unverified' if target.startswith(('/usr/lib/', '/System/')) else
                                   'not bundled; system Swift/runtime resolution unverified')
            binaries.append(item)
    info = plistlib.loads(archive.read(base+'Info.plist'))
    exe = archive.read(base+info['CFBundleExecutable'])
    # Only source-path-shaped strings are reported, never arbitrary URLs/tokens.
    paths = sorted({x.decode('ascii') for x in re.findall(rb'MilYan/[A-Za-z0-9_]+\.swift', exe)})
    source_files = [n for n in members if n.endswith(('.swift', '.m', '.mm', '.rs', '.pbxproj', '.storyboard'))]
    return {'files': inventory, 'macho_images': binaries, 'bundled_source_files': source_files,
            'embedded_source_path_hints': paths, 'source_hints_are_source_code': False,
            'runtime_dependencies_verified_on_device': False,
            'warning': 'Keep all Swift libraries; static paths do not prove device loader compatibility.'}
