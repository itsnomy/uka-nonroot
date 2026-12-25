#!/usr/bin/env bash
# UKA 5.21 non-root port setup.
# Rebuilds a self-contained UKA tree in ./noroot and rewrites all hardcoded
# /data/local paths to it. No root, no Magisk, no /system writes.
# Requires: unzip, xz-utils (tar), python3, and busybox (pkg install busybox).
set -euo pipefail

SRC_ZIP="${1:-/data/user/0/ai.antigem/files/home/.antigem/uploads/36cccb1821c84bc3/UKA_5.21_magisk_EN_DeGRuS.zip}"
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$HERE/noroot"
STAGE="$HERE/.setup"

rm -rf "$STAGE" "$ROOT"
mkdir -p "$STAGE" "$ROOT"

unzip -o -q "$SRC_ZIP" bin.tar.xz binary.tar.xz aik.tar.xz python39.tar.xz uninstall.sh -d "$STAGE"

echo "[1/6] extracting bins"
tar xJf "$STAGE/bin.tar.xz" -C "$ROOT"
echo "[2/6] extracting kitchen payload"
tar xJf "$STAGE/binary.tar.xz" -C "$ROOT"
echo "[3/6] extracting AIK-mobile"
tar xJf "$STAGE/aik.tar.xz" -C "$ROOT/local"
# 256 MB ext4 ramdisk placeholder: only used by the root-only live remount
rm -f "$ROOT/local/AIK-mobile/bin/ramdisk.img"
cp "$STAGE/uninstall.sh" "$ROOT/uninstall.sh"

echo "[5/6] rewriting hardcoded paths -> $ROOT"
grep -rIl 'data/local' "$ROOT/bin" "$ROOT/local" 2>/dev/null | while read -r f; do
    sed -i "s#/data/local#$ROOT/local#g; s#data/local#$ROOT/local#g" "$f"
done
# uninstaller points into Magisk's module dir; make it point at our tree
sed -i "s#/data/adb/modules/UKA#$ROOT#g" "$ROOT/bin/menu" 2>/dev/null || true

echo "[6/6] applying non-root fixes"
# --- python39 is a 32-bit dynamic ARM build: no /system/bin/linker on a
#     64-bit-only device. Replace the wrapper with the host python3.
cat > "$ROOT/bin/python39" <<'EOF'
#!/system/bin/sh
exec python3 "$@"
EOF
cat > "$ROOT/bin/pip39" <<'EOF'
#!/system/bin/sh
exec python3 -m pip "$@"
EOF
chmod +x "$ROOT/bin/python39" "$ROOT/bin/pip39"

# --- bundled busybox dies with SIGSYS on grep/awk in an app sandbox.
#     Use the 64-bit system busybox; fall back to AIK's busybox.
if command -v busybox >/dev/null 2>&1; then
    cp "$(command -v busybox)" "$ROOT/local/binary/busybox"
else
    cp "$ROOT/local/AIK-mobile/bin/busybox" "$ROOT/local/binary/busybox"
fi
chmod +x "$ROOT/local/binary/busybox"

# --- ext4 extractor calls chown, which needs root; chown is only cosmetic
#     for a non-root unpack (modes are still applied).
python3 - "$ROOT/local/binary/bin_system/imgextractor1.py" <<'EOF'
import sys
p = sys.argv[1]
s = open(p).read()
s = s.replace("""                        os.chmod(dir_target, int(mode, 8))
                        os.chown(dir_target, uid, gid)""",
"""                       os.chmod(dir_target, int(mode, 8))
                        if os.geteuid() == 0:
                             os.chown(dir_target, uid, gid)""")
s = s.replace("""                       os.chmod(file_target, int(mode, 8))
                        os.chown(file_target, uid, gid)""",
"""                        os.chmod(file_target, int(mode, 8))
                        if os.geteuid() == 0:
                            os.chown(file_target, uid, gid)""")
open(p, 'w').write(s)
EOF

# --- AIK-mobile mounts an ext4 ramdisk via loop device on startup;
#     that step is only for the live "remount ramdisk" feature.
for f in "$ROOT/local/AIK-mobile/unpackimg.sh" "$ROOT/local/AIK-mobile/repackimg.sh"; do
    sed -i 's@^\( *\)\$bin/remount.sh --mount-only || return 1;@\1# non-root port: ramdisk remount needs loop mount, skipped\n\1# &@' "$f"
done
sed -i '/cp -f \$bin\/ramdisk.img split_img/d' "$ROOT/local/AIK-mobile/unpackimg.sh"

# --- ramdisk.img was removed (256 MB root-only mount placeholder); drop it
#     from the chmod lines so AIK scripts run without "No such file" warnings.
# --- AIK.s unpackimg.sh sources ker_ver from its own dir, but the original
#     zip ships it in local/binary; copy it so "Done!" has no missing-file error.
cp "$ROOT/local/binary/ker_ver" "$ROOT/local/AIK-mobile/ker_ver" 2>/dev/null || true

for f in "$ROOT/local/AIK-mobile/unpackimg.sh" "$ROOT/local/AIK-mobile/repackimg.sh" "$ROOT/local/AIK-mobile/cleanup.sh"; do
    sed -i 's# \$bin/ramdisk.img##g' "$f"
done

# --- typo /dev/nul (Android's /dev has it as null; creating it needs root)
grep -rl '/dev/nul\b' "$ROOT/local/binary" 2>/dev/null | while read -r f; do
    python3 - "$f" <<'EOF'
import re, sys
p = sys.argv[1]
s = open(p, errors='surrogateescape').read()
s = re.sub(r'/dev/nul(?!l)', '/dev/null', s)
open(p, 'w', errors='surrogateescape').write(s)
EOF
done

# --- menus 8 (.dat) and 9 (.br) use ${dir} before menu 7 sets it; define it
#     globally at main_menu so those menus work when entered directly.
python3 - "$ROOT/bin/menu" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p).read()
old = ' main_menu(){\n echo -en "\\E[32;1m"'
new = ' main_menu(){\n dir=' + sys.argv[1].replace('/bin/menu', '') + '/local/binary\n echo -en "\\E[32;1m"'
if old in s:
    s = s.replace(old, new, 1)
    print("patched main_menu global dir")
open(p, 'w').write(s)
PYEOF

# --- Python 3.12+ removed 'imp'; img2sdat's common.py still imports it.
cat > "$ROOT/local/binary/bin_system/img2sdat-master/imp.py" <<'PYEOF'
"""Compatibility shim for the removed stdlib 'imp' module (Python 3.12+)."""
import os, sys, importlib.util, importlib.machinery

def find_module(name, path=None):
    if path is None:
        path = sys.path
    if isinstance(path, str):
        path = [path]
    for d in path:
        for suffix in (".py", ".pyc"):
            filename = os.path.join(d, name + suffix)
            if os.path.isfile(filename):
                if suffix == ".py":
                    return (None, filename, (".py", "r", -1))
                return (open(filename, "rb"), filename, (".pyc", "rb", -1))
    raise ImportError("No module named " + name)

def load_module(name, info):
    file, filename, details = info
    loader = importlib.machinery.SourceFileLoader(name, filename)
    spec = importlib.util.spec_from_loader(name, loader)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    loader.exec_module(module)
    if file is not None:
        try:
            file.close()
        except Exception:
            pass
    return module

def new_module(name, *args, **kwargs):
    return type(sys)(name)
PYEOF

# --- sdat2img (.dat -> .img) is a single pure-Python file, works on host python3
tar xJf "$STAGE/python39.tar.xz" -C "$STAGE" python39/sdat2img.py 2>/dev/null || true
[ -f "$STAGE/python39/sdat2img.py" ] && cp "$STAGE/python39/sdat2img.py" "$ROOT/bin/sdat2img.py"
cat > "$ROOT/bin/sdat2img" <<'EOF'
#!/system/bin/sh
DIR="$(cd "$(dirname "$0")" && pwd)"
if [ -z "$1" ] || [ -z "$2" ] || [ -z "$3" ]; then
  echo "Usage: sdat2img <transfer_list> <new_dat> <output_img>"; exit 1
fi
exec python3 "$DIR/sdat2img.py" "$1" "$2" "$3"
EOF

chmod +x "$ROOT/bin/sdat2img"

# --- erofs unpack: extract.erofs prints non-fatal "err=-13 type=LINK" warnings
#     for absolute symlinks it cannot lstat as non-root. Show only on failure.
python3 - "$ROOT/local/binary/unpack_img_erofs" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p).read()
old = ''' rm -f config/exception.log
 if [ ! -z "$(getprop ro.product.cpu.abilist64)" ]; then
  extract.erofs64 -x -f -i "$file" 1>/dev/null
 else
  extract.erofs -x -f -i "$file" 1>/dev/null
 fi
if [ $(echo $?) -eq "0" -a ! -s config/exception.log ]; then'''
new = ''' rm -f config/exception.log erofs_extract.log
 if [ ! -z "$(getprop ro.product.cpu.abilist64)" ]; then
  extract.erofs64 -x -f -i "$file" 1>/dev/null 2>erofs_extract.log
 else
  extract.erofs -x -f -i "$file" 1>/dev/null 2>erofs_extract.log
 fi
 erofs_rc=$?
 if [ "$erofs_rc" -ne "0" ] || grep -qv 'type=LINK' erofs_extract.log 2>/dev/null; then
  echo ".....extract.erofs diagnostics (from erofs_extract.log):"
  tail -20 erofs_extract.log 2>/dev/null
 fi
 busybox rm -f erofs_extract.log 2>/dev/null
if [ "$erofs_rc" -eq "0" -a ! -s config/exception.log ]; then'''
if old in s:
    s = s.replace(old, new, 1)
    print("patched unpack_img_erofs")
open(p, 'w').write(s)
PYEOF

# --- python deps for the bundled scripts
python3 - <<'EOF'
import importlib, subprocess, sys
need = [("Crypto", "pycryptodome"), ("docopt", "docopt"), ("google.protobuf", "protobuf")]
for mod, pkg in need:
    try:
        importlib.import_module(mod)
    except Exception:
        subprocess.check_call([sys.executable, "-m", "pip", "install", "--quiet", pkg])
EOF

chmod -R u+rwX "$ROOT"
find "$ROOT/bin" "$ROOT/local/binary" -maxdepth 1 -type f -exec chmod u+x {} + 2>/dev/null || true
find "$ROOT/local/AIK-mobile" -name '*.sh' -exec chmod u+x {} + 2>/dev/null || true

rm -rf "$STAGE"
echo "done: $ROOT"
echo "launch with: sh $HERE/uka"
