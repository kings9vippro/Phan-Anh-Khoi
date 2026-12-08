#!/bin/bash
set -euo pipefail
# Signing is a separately reviewed, local/private operation, never a CI step.
if [[ -n "${CI:-}" || -n "${GITHUB_ACTIONS:-}" ]]; then
  echo 'Signing in CI is disabled. Use a reviewed private signing environment.' >&2
  exit 1
fi
if [[ "${SIGNING_REVIEWED:-}" != 'yes' ]]; then
  echo 'Verify signing identity, profile, entitlement migration and private key storage first; then set SIGNING_REVIEWED=yes locally.' >&2
  exit 1
fi
umask 077
DIR="$(mktemp -d)"
KC="$DIR/signing.keychain-db"
cleanup() { security delete-keychain "$KC" >/dev/null 2>&1 || true; rm -rf "$DIR"; }
trap cleanup EXIT
printf '%s' "$P12" | base64 -D > "$DIR/cert.p12"
printf '%s' "$PROFILE" | base64 -D > "$DIR/profile"
KCPASS="$(openssl rand -hex 24)"
security create-keychain -p "$KCPASS" "$KC"
security set-keychain-settings -lut 3600 "$KC"
security unlock-keychain -p "$KCPASS" "$KC"
security import "$DIR/cert.p12" -k "$KC" -P "$P12_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -s -k "$KCPASS" "$KC" >/dev/null
security cms -D -i "$DIR/profile" > "$DIR/profile.plist"
ditto build/expanded/Payload "$DIR/Payload"
APP="$(find "$DIR/Payload" -maxdepth 1 -type d -name '*.app' -print -quit)"
# Refuse to guess entitlements for app extensions or nested applications.
if find "$APP" -mindepth 1 -type d \( -name '*.appex' -o -name '*.app' \) | grep -q .; then
  echo 'Nested app/extension needs separate provisioning' >&2; exit 1
fi
EXEC="$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$APP/Info.plist")"
# An encrypted executable cannot become installable by re-signing.
if otool -l "$APP/$EXEC" | awk '/cryptid/ && $2 != 0 {bad=1} END {exit !bad}'; then
  echo 'Executable is encrypted; use an authorized unencrypted build' >&2; exit 1
fi
ORIG="$DIR/original"
mkdir "$ORIG"
unzip -q MilYan.ipa -d "$ORIG"
ORIG_APP="$(find "$ORIG/Payload" -maxdepth 1 -type d -name '*.app' -print -quit)"
codesign -d --entitlements :- "$ORIG_APP" > "$DIR/original-entitlements.plist" 2>/dev/null
python3 - "$APP/Info.plist" "$DIR/profile.plist" "$DIR/original-entitlements.plist" "$DIR/entitlements.plist" <<'PY'
import sys, plistlib, pathlib, fnmatch, datetime
info, profile = (plistlib.loads(pathlib.Path(x).read_bytes()) for x in sys.argv[1:3])
expiry=profile["ExpirationDate"]
now=datetime.datetime.now(expiry.tzinfo) if expiry.tzinfo else datetime.datetime.utcnow()
if expiry <= now: raise SystemExit("Provisioning profile expired")
allowed=profile["Entitlements"]
prefix=allowed["application-identifier"].split(".",1)[0]
app_id=prefix+"."+info["CFBundleIdentifier"]
if not fnmatch.fnmatchcase(app_id,allowed["application-identifier"]):
    raise SystemExit("Provisioning profile does not cover existing bundle ID")
p=pathlib.Path(sys.argv[3])
if not p.stat().st_size:
    raise SystemExit("Original entitlements absent; explicit identity review and source build required")
original=plistlib.loads(p.read_bytes())
out={"application-identifier":app_id}
for k in ("com.apple.developer.team-identifier","get-task-allow"):
    if k in allowed: out[k]=allowed[k]
old_app=original.get("application-identifier")
if old_app and old_app != app_id:
    raise SystemExit("Original app identity differs; source-level entitlement migration required")
def permits(value,pattern):
    if isinstance(value,str) and isinstance(pattern,str): return fnmatch.fnmatchcase(value,pattern)
    if isinstance(value,list) and isinstance(pattern,list): return all(any(permits(v,p) for p in pattern) for v in value)
    return value == pattern
for k,v in original.items():
    if k in out: continue
    if k not in allowed or not permits(v,allowed[k]):
        raise SystemExit("Provisioning profile does not allow original entitlement: "+k)
    out[k]=v
pathlib.Path(sys.argv[4]).write_bytes(plistlib.dumps(out))
PY
cp "$DIR/profile" "$APP/embedded.mobileprovision"
while IFS= read -r -d '' f; do
  codesign --force --sign "$IDENTITY" --keychain "$KC" --timestamp=none "$f"
done < <(find "$APP" -type f -name '*.dylib' -print0)
while IFS= read -r -d '' f; do
  codesign --force --sign "$IDENTITY" --keychain "$KC" --timestamp=none "$f"
done < <(find "$APP" -depth -type d -name '*.framework' -print0)
codesign --force --sign "$IDENTITY" --keychain "$KC" --timestamp=none --entitlements "$DIR/entitlements.plist" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
mkdir -p build/signed
OUT="$(pwd)/build/signed/Phan-Anh-Khoi.ipa"
(cd "$DIR" && ditto -c -k --keepParent Payload "$OUT")
unzip -tq "$OUT"
