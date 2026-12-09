#!/usr/bin/env python3
"""Static release-boundary checks; does not compile Swift or validate iOS behavior."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import plistlib
import re
import sys
import zipfile

ORIGINAL_SHA256 = 'b63a24b135e9f7f32af38573619b3814bf17bf1eee5493dd5db2a382b57426fd'
ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / 'ios/PhanAnhKhoi'
PROJECT = ROOT / 'ios/PhanAnhKhoi.xcodeproj/project.pbxproj'


def require(condition, message):
    if not condition:
        raise ValueError(message)


def verify_source():
    original = ROOT / 'MilYan.ipa'
    require(hashlib.file_digest(original.open('rb'), 'sha256').hexdigest() == ORIGINAL_SHA256,
            'Retained legacy IPA changed')
    require(APP.is_dir() and PROJECT.is_file(), 'Native application/project missing')
    files = sorted(p for p in APP.rglob('*') if p.is_file())
    require(files, 'Native app has no files')
    project = PROJECT.read_text()
    require('com.phamanhkhoi.player' in project, 'New target identity missing')
    require(re.search(r'MARKETING_VERSION"?\s*=\s*"?1\.1\.0"?\s*;', project), 'Expected native version 1.1.0')
    require(re.search(r'CURRENT_PROJECT_VERSION"?\s*=\s*"?2"?\s*;', project), 'Expected native build 2')
    require(not re.search(r'milyan|\.ipa\b|\bPayload/', project, re.I), 'Project refers to legacy package/binary')
    swift_files = [p for p in files if p.suffix == '.swift']
    require(swift_files, 'No real Swift source')
    # The checked-in project uses explicit source entries (not recovered binary code).
    for p in swift_files:
        require(p.name in project, f'Swift file absent from Xcode project: {p.relative_to(ROOT)}')
    # Error messages are localized too; fallback English alone can hide missing keys.
    localizations = {}
    for language in ('en', 'vi'):
        text = (APP / f'UI/Resources/{language}.lproj/Localizable.strings').read_text()
        entries = re.findall(r'"([^"\\]+)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;', text)
        localizations[language] = dict(entries)
        require(len(entries) == len(localizations[language]), 'Duplicate localization keys: '+language)
    require(set(localizations['en']) == set(localizations['vi']), 'EN/VI localization keys differ')
    for key, value in localizations['en'].items():
        require(sorted(re.findall(r'%[@df]', value)) == sorted(re.findall(r'%[@df]', localizations['vi'][key])),
                'Localization format placeholders differ: '+key)
    for p in swift_files:
        for key in re.findall(r'audioText\("([^"\\]+)"', p.read_text()):
            require(key in localizations['en'], 'Missing audio localization key: '+key)
    infos = list(APP.rglob('Info.plist'))
    require(len(infos) == 1, 'Expected one application Info.plist')
    info = plistlib.loads(infos[0].read_bytes())
    require(info.get('CFBundleDisplayName') == 'Phan Anh Khôi', 'App display name mismatch')
    require('audio' in info.get('UIBackgroundModes', []), 'Background audio mode missing')
    disallowed_suffixes = {'.ipa', '.dylib', '.a', '.nib', '.car', '.p12', '.pfx', '.mobileprovision', '.key', '.pem'}
    text_suffixes = {'.swift', '.plist', '.strings', '.xcstrings', '.json', '.entitlements', '.storyboard', '.md', '.txt'}
    with zipfile.ZipFile(original) as old:
        old_hashes = {hashlib.sha256(old.read(n)).digest() for n in old.namelist() if not n.endswith('/')}
    legal_mentions = []
    for p in files:
        relative = str(p.relative_to(ROOT))
        require(not p.is_symlink(), f'Release target symlink is not allowed: {relative}')
        require(p.suffix.lower() not in disallowed_suffixes, f'Binary/signing material in source target: {relative}')
        data = p.read_bytes()
        require(not data.startswith((b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe', b'\x7fELF')), f'Executable bundled in source target: {relative}')
        require(hashlib.sha256(data).digest() not in old_hashes, f'Resource copied from retained legacy IPA: {relative}')
        require(b'PRIVATE KEY-----' not in data, f'Private key material in release target: {relative}')
        if p.suffix.lower() not in text_suffixes:
            continue
        text = data.decode('utf-8')
        if re.search(r'milyan|com\.milyan|0\.18\.21', text, re.I):
            if 'acknowledg' in p.stem.lower() or 'license' in p.stem.lower():
                legal_mentions.append(relative)
            else:
                raise ValueError(f'Legacy branding in new release target: {relative}')
        source_without_comments = re.sub(r'//[^\n]*|/\*[\s\S]*?\*/', '', text) if p.suffix == '.swift' else text
        require(not re.search(r'MPVolumeView|MPMusicPlayerController|systemMusicPlayer|applicationMusicPlayer|outputVolume\s*=', source_without_comments),
                f'System-volume control API in app source: {relative}')
    return {
        'static_release_boundary': 'pass',
        'legacy_ipa_sha256': ORIGINAL_SHA256,
        'new_identity': 'com.phamanhkhoi.player',
        'native_version': '1.1.0 (2)',
        'swift_source_files': len(swift_files),
        'checked_release_files': len(files),
        'legal_only_legacy_mentions': legal_mentions,
        'legacy_resources_reused': False,
        'swift_build': 'not performed by this script',
        'simulator_or_device_runtime': 'not performed by this script',
        'signed': False,
    }


def verify_built_app(app):
    """Inspect the actual unsigned device bundle, not source declarations."""
    app = Path(app).resolve()
    require(app.is_dir() and app.suffix == '.app', 'Built .app directory missing')
    info_path = app / 'Info.plist'
    info = plistlib.loads(info_path.read_bytes())
    require(info.get('CFBundleIdentifier') == 'com.phamanhkhoi.player', 'Built app identity mismatch')
    require(info.get('CFBundleDisplayName') == 'Phan Anh Khôi', 'Built display name mismatch')
    require(info.get('CFBundleShortVersionString') == '1.1.0', 'Built version mismatch')
    require(str(info.get('CFBundleVersion')) == '2', 'Built version/build mismatch')
    executable = info.get('CFBundleExecutable')
    require(isinstance(executable, str) and executable not in ('', '.', '..')
            and Path(executable).name == executable and '\\' not in executable, 'Unsafe built executable path')
    executable_path = app / executable
    binary = executable_path.read_bytes()
    require(binary[:4] == b'\xcf\xfa\xed\xfe' and len(binary) >= 32, 'Built executable is not a thin Mach-O')
    require(int.from_bytes(binary[4:8], 'little') == 0x100000c, 'Built device executable is not arm64')
    require(executable_path.stat().st_mode & 0o111, 'Built executable is not executable')
    require('audio' in info.get('UIBackgroundModes', []), 'Built background audio mode missing')
    files = sorted(p for p in app.rglob('*') if p.is_file())
    with zipfile.ZipFile(ROOT / 'MilYan.ipa') as old:
        old_hashes = {hashlib.sha256(old.read(n)).digest() for n in old.namelist() if not n.endswith('/')}
    legal_mentions = []
    for p in files:
        rel = str(p.relative_to(app))
        require(not p.is_symlink(), f'Built bundle symlink not allowed: {rel}')
        require(p.name != 'embedded.mobileprovision' and p.suffix.lower() not in {'.p12', '.pfx', '.key', '.pem', '.mobileprovision'},
                f'Signing/device material in public unsigned bundle: {rel}')
        require('_CodeSignature' not in p.parts, 'Public unsigned bundle unexpectedly contains signing resources')
        data = p.read_bytes()
        # Xcode generates the standard APPL/???? package marker independently.
        # Matching these eight metadata bytes is not reuse of app artwork or code.
        generated_package_marker = rel == 'PkgInfo' and data == b'APPL????'
        require(generated_package_marker or hashlib.sha256(data).digest() not in old_hashes,
                f'Built resource copied from retained IPA: {rel}')
        require(b'PRIVATE KEY-----' not in data, f'Private key material in built bundle: {rel}')
        require(b'--uitest-fixture' not in data and b'--uitest-reset' not in data and b'--uitest-restore-fixture' not in data,
                f'DEBUG UI fixture strings leaked into Release: {rel}')
        # Decode binary property lists/UTF-16 strings too: Vietnamese localization values
        # can store ASCII brand letters interleaved with NULs in a binary plist.
        searchable = data
        if p.suffix.lower() in {'.plist', '.strings'}:
            try:
                searchable += json.dumps(plistlib.loads(data), ensure_ascii=False).encode('utf-8')
            except (plistlib.InvalidFileException, ValueError):
                for encoding in ('utf-8', 'utf-16'):
                    try:
                        searchable += data.decode(encoding).encode('utf-8')
                    except UnicodeError:
                        pass
        if re.search(rb'milyan|com\.milyan|0\.18\.21', searchable, re.I):
            if 'acknowledg' in p.stem.lower() or 'license' in p.stem.lower():
                legal_mentions.append(rel)
            else:
                raise ValueError(f'Legacy branding in actual built bundle: {rel}')
    return {
        'built_release_boundary': 'pass',
        'bundle_id': info['CFBundleIdentifier'],
        'version': info['CFBundleShortVersionString'],
        'build': str(info['CFBundleVersion']),
        'executable_architecture': 'arm64',
        'files_checked': len(files),
        'debug_fixture_present': False,
        'legacy_resources_reused': False,
        'legal_only_legacy_mentions': legal_mentions,
        'signature_validated': False,
        'artifact_label': 'unsigned',
        'runtime_or_device_verified_by_this_script': False,
    }


def inspect_legacy_artifact(path):
    """Optional R4 artifact inventory. Never counts as source/UI/audio testing."""
    path = Path(path)
    with zipfile.ZipFile(path) as outer:
        ipa_members = [n for n in outer.namelist() if n.lower().endswith('.ipa')]
        if ipa_members:
            require(len(ipa_members) == 1, 'Expected one legacy IPA in artifact')
            with zipfile.ZipFile(io.BytesIO(outer.read(ipa_members[0]))) as nested:
                return _legacy_metadata(nested, path)
        return _legacy_metadata(outer, path)


def _legacy_metadata(archive, path):
    infos = [n for n in archive.namelist() if n.count('/') == 2 and n.endswith('.app/Info.plist')]
    require(len(infos) == 1, 'Expected one compiled legacy app')
    require(archive.testzip() is None, 'Legacy artifact ZIP CRC failed')
    info = plistlib.loads(archive.read(infos[0]))
    return {
        'path': str(path),
        'artifact_sha256': hashlib.file_digest(path.open('rb'), 'sha256').hexdigest(),
        'display_name': info.get('CFBundleDisplayName'),
        'bundle_id': info.get('CFBundleIdentifier'),
        'version': info.get('CFBundleShortVersionString'),
        'build': info.get('CFBundleVersion'),
        'files': len([n for n in archive.namelist() if not n.endswith('/')]),
        'classification': 'compiled legacy packaging artifact only',
        'runtime_verified': False,
        'signature_verified': False,
        'source_reuse_authorized_by_this_inspection': False,
    }


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, help='Actual unsigned Release arm64 .app bundle to inspect')
    parser.add_argument('--legacy-artifact', type=Path, help='Optional retained/R4 IPA or artifact ZIP; inventory only')
    args = parser.parse_args()
    try:
        result = {'source': verify_source()}
        if args.app is not None:
            result['built_app'] = verify_built_app(args.app)
        if args.legacy_artifact is not None:
            result['legacy_artifact_inventory_only'] = inspect_legacy_artifact(args.legacy_artifact)
        print(json.dumps(result, ensure_ascii=False, indent=2))
    except (ValueError, OSError, KeyError, plistlib.InvalidFileException, zipfile.BadZipFile) as error:
        print(f'Source release boundary failed: {error}', file=sys.stderr)
        raise SystemExit(1)
