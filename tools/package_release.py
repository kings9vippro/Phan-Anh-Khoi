#!/usr/bin/env python3
"""Produce a verified unsigned review ZIP. Apple signing is deliberately separate."""
import argparse
import contextlib
import hashlib
import io
import json
from pathlib import Path
import shutil
import tempfile
import zipfile
from audit_ipa import audit
from deep_inspect import inspect_archive
from rebrand import unpack, rebrand, digest
from verify_rebrand import main as verify


def build(original, output):
    original, output = Path(original).resolve(), Path(output).resolve()
    input_hash = digest(original)
    output.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(prefix='phan-anh-khoi-') as tmp:
        root = Path(tmp)/'expanded'
        app = unpack(original, root)
        original_files = [{'path': str(p.relative_to(root)), 'bytes': p.stat().st_size,
                           'sha256': digest(p)} for p in sorted(root.rglob('*')) if p.is_file()]
        report = rebrand(app)
        report['original_files'] = original_files
        report['input_sha256'] = input_hash
        report['output_files'] = [{'path': str(p.relative_to(root)), 'bytes': p.stat().st_size,
                                   'sha256': digest(p)} for p in sorted(root.rglob('*')) if p.is_file()]
        manifest = output/'manifest.json'
        manifest.write_text(json.dumps(report, ensure_ascii=False, indent=2)+'\n')
        ipa = output/'Phan-Anh-Khoi-unsigned.ipa'
        with zipfile.ZipFile(ipa, 'w', zipfile.ZIP_DEFLATED) as archive:
            for p in sorted((root/'Payload').rglob('*')):
                if p.is_file():
                    archive.write(p, p.relative_to(root))
        captured = io.StringIO()
        with contextlib.redirect_stdout(captured):
            verify(original, ipa, manifest)
        (output/'verification.json').write_text(captured.getvalue())
        result = audit(original, ipa)
        with zipfile.ZipFile(ipa) as archive:
            result['deep_inventory'] = inspect_archive(archive, str(app.relative_to(root))+'/')
        (output/'audit.json').write_text(json.dumps(result, ensure_ascii=False, indent=2)+'\n')
        assert digest(original) == input_hash, 'Original IPA changed'
    repo = Path(__file__).resolve().parent.parent
    shutil.copyfile(repo/'LICENSE', output/'LICENSE')
    shutil.copyfile(repo/'docs/STATUS.md', output/'STATUS.md')
    shutil.copyfile(repo/'docs/ESIGN.md', output/'ESIGN.md')
    (output/'READ-ME.txt').write_text(
        'Phan Anh Khôi — UNSIGNED REVIEW PACKAGE\n'
        'This IPA is not Apple-signed and has not been installed/tested on iPhone.\n'
        'Packaging/static checks passed; they do not prove runtime compatibility.\n'
        'Apple identity, provisioning and Bundle ID migration are still required.\n'
        'No certificate, private key, password or provisioning profile is included.\n'
        'Original attribution is in CustomBuildCredits.txt inside the IPA; see LICENSE.\n')
    files = sorted(p for p in output.iterdir() if p.is_file())
    (output/'SHA256SUMS.txt').write_text(''.join(f'{digest(p)}  {p.name}\n' for p in files))
    files.append(output/'SHA256SUMS.txt')
    bundle = output/'Phan-Anh-Khoi-unsigned-review.zip'
    with zipfile.ZipFile(bundle, 'w', zipfile.ZIP_DEFLATED) as archive:
        for p in files:
            archive.write(p, p.name)
    with zipfile.ZipFile(bundle) as archive:
        assert archive.testzip() is None
        for p in files:
            assert hashlib.sha256(archive.read(p.name)).hexdigest() == digest(p)
    return {'zip': str(bundle), 'sha256': digest(bundle), 'signed': False, 'iphone_tested': False}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('original', type=Path)
    parser.add_argument('output', type=Path, help='New output directory; existing directories are refused')
    args = parser.parse_args()
    print(json.dumps(build(args.original, args.output), ensure_ascii=False, indent=2))
