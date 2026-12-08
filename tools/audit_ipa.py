#!/usr/bin/env python3
"""Read-only identity/launch audit. Never proves iOS runtime or signing validity."""
import json
from pathlib import Path
import plistlib
import struct
import sys
import zipfile
from verify_rebrand import require


def signature_summary(data):
    require(data[:4] == b'\xcf\xfa\xed\xfe', 'Expected thin little-endian Mach-O arm64')
    require(len(data) >= 32, 'Truncated Mach-O header')
    count, size = struct.unpack_from('<II', data, 16)
    end = 32 + size
    require(end <= len(data), 'Truncated load commands')
    pos, cryptids, slots, entitlement_keys = 32, [], [], []
    found = False
    for _ in range(count):
        require(pos + 8 <= end, 'Truncated load command')
        cmd, length = struct.unpack_from('<II', data, pos)
        require(length >= 8 and pos + length <= end, 'Invalid load command size')
        if cmd == 0x2c:
            require(length >= 24, 'Truncated encryption command')
            cryptids.append(struct.unpack_from('<I', data, pos+16)[0])
        if cmd == 0x1d:
            require(length >= 16 and not found, 'Invalid signature command')
            found = True
            offset, length_sig = struct.unpack_from('<II', data, pos+8)
            sig = data[offset:offset+length_sig]
            require(len(sig) == length_sig and len(sig) >= 12, 'Truncated signature')
            magic, total, n = struct.unpack_from('>III', sig)
            require(magic == 0xfade0cc0 and 12+8*n <= total <= len(sig), 'Invalid signature superblob')
            for j in range(n):
                slot, off = struct.unpack_from('>II', sig, 12+8*j)
                require(12+8*n <= off and off+8 <= total, 'Invalid signature slot')
                blob_magic, blob_len = struct.unpack_from('>II', sig, off)
                require(blob_len >= 8 and off+blob_len <= total, 'Truncated signature blob')
                slots.append(slot)
                if blob_magic == 0xfade7171:
                    entitlements = plistlib.loads(sig[off+8:off+blob_len])
                    entitlement_keys = sorted(entitlements)
        pos += length
    require(pos == end, 'Load command size mismatch')
    return {'cryptids': cryptids, 'signature_present': found, 'signature_slots': slots,
            'xml_entitlement_keys': entitlement_keys,
            'xml_entitlements_present': 5 in slots,
            'der_entitlements_present': 7 in slots,
            'cms_signature_present': 0x10000 in slots,
            'signature_validity': 'not verified; structural inspection only'}


def audit(original, derivative):
    with zipfile.ZipFile(original) as old, zipfile.ZipFile(derivative) as new:
        infos = [n for n in new.namelist() if n.count('/') == 2 and n.endswith('.app/Info.plist')]
        require(len(infos) == 1, 'Expected one app')
        path = infos[0]
        base = path.rsplit('/', 1)[0]+'/'
        info = plistlib.loads(new.read(path))
        before = plistlib.loads(old.read(path))
        exe = new.read(base+info['CFBundleExecutable'])
        sig = signature_summary(exe)
        storyboard = base+info['UILaunchStoryboardName']+'.storyboardc/'
        nibs = [n for n in new.namelist() if n.startswith(storyboard) and not n.endswith('/')]
        require(nibs and all(new.read(n) == old.read(n) for n in nibs), 'Storyboard changed or missing')
        require(any(b'MilYanLogo' in new.read(n) for n in nibs), 'Launch logo reference missing')
        require(all(base+'MilYanLogo'+scale+'.png' in new.namelist() for scale in ('@2x', '@3x')), 'Launch logo resources missing')
        launches = []
        for entry in info['UILaunchImages']:
            matches = [n for n in new.namelist() if n.startswith(base+entry['UILaunchImageName']+'@') and n.endswith('.png')]
            require(len(matches) == 1, 'Launch image missing or ambiguous')
            launches.extend(matches)
        require(len(launches) == len(set(launches)) == 3, 'Expected three distinct launch PNGs')
        # These exact user-facing strings are evidence of unresolved compiled UI.
        labels = [s for s in ('Welcome to MilYan', 'Welcome to MilYan!', 'Delete MilYan account?',
                              'MilYan Account', 'MilYan development', 'MilYan source code') if s.encode() in exe]
        return {'original_bundle_id': before['CFBundleIdentifier'], 'metadata_bundle_id': info['CFBundleIdentifier'],
                'identity_runtime_verified': False, 'signing_ready': False,
                'signing_blockers': ['Apple registration, signing identity and private storage unverified',
                                     'Original entitlement/service migration requires source and explicit review'],
                'original_executable_signature': sig,
                'launch_pngs': launches, 'storyboard_files_unchanged': nibs,
                'storyboard_logo_reference': 'MilYanLogo (resource key retained; PNG content replaced)',
                'compiled_user_label_candidates': labels, 'labels_confirmed_on_device': False,
                'runtime_class_retained': 'MilYan.SceneDelegate',
                'device_test': 'not run', 'signed_derivative': False}


if __name__ == '__main__':
    result = audit(*sys.argv[1:3])
    Path(sys.argv[3]).write_text(json.dumps(result, ensure_ascii=False, indent=2)+'\n')
    print(json.dumps(result, ensure_ascii=False, indent=2))
