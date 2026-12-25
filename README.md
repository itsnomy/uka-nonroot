# UKA Non-Root — Universal Kitchen for Android (terminal)

UKA (Unpacker Kitchen for Android) ported to run
without root, Magisk, or `/system` writes — straight from the any Terminal tool(
Termux/adb). Everything lives in `./noroot`.
Before setting UKA Download the Zip from here...
https://xdaforums.com/attachments/uka_5-21_magisk_en_degrus-zip.5977629/
## Setup & run

```sh
bash setup_noroot.sh   # once: extracts the original UKA zip into ./noroot
sh uka                 # launch the kitchen menu
```

Keep the folder at a stable path — the scripts use absolute paths generated at
setup time. If you move the folder, re-run `setup_noroot.sh`.

## What works

- Unpack/build `.img` (ext4, erofs, super, sparse raw)
- Boot/recovery unpack & repack (AIK-mobile)
- Sparse ↔ raw, `.dat`/`.br` conversion
- `file_contexts` extraction, full original menu

## Non-root fixes baked in by setup_noroot.sh

- Paths rewritten from `/data/local` to this folder
- Bundled 32-bit `python39` replaced with host `python3`
- System busybox used (bundled one dies with `Bad system call`)
- `chown` skipped when not root; AIK loop-mount step skipped
- `/dev/nul` typo → `/dev/null`
- Python 3.14 `imp` shim for `img2sdat` (`.dat` conversion)
- `sdat2img` wrapper using host python3
- menus 8/9 (`.dat`/`.br`) work when entered directly (`dir` defined globally)
- erofs unpack LINK warnings shown only on real failure

## Rebuilding an image that fails with "out of space"

Give it headroom: build with input size = original + 128 MB, or enter `128` at
the free-space prompt. Verified on a 2 GB image.

## Needs root

- Mount raw images (menu 4) — loop mount is a kernel privilege.
