#!/usr/bin/env bash
#
# 360T7 layout guard for the hanwckf 108M UBI (NMBM) U-Boot.
#
# Runs from openwrt/ via scripts/apply-config.sh, right after .config is
# installed and before make defconfig / compilation.
#
# U-Boot contract:  bl2 @ 0x000000 (1M), u-boot-env @ 0x100000 (512k),
#                   Factory @ 0x180000 (2M), fip @ 0x380000 (2M),
#                   ubi @ 0x580000 (0x6c00000 = 108M), ...
# Boot contract:    FIT kernel+rootfs inside the "fit" UBI volume,
#                   root=/dev/fit0, env in UBI, sysupgrade.itb artifact.
#
# chasey-dev 25.12 already carries this layout; this hook verifies it on every
# build and restores the known-good DTS partition table and filogic.mk image
# rules automatically if a future upstream change drifts from it.
#
set -euo pipefail

: "${GITHUB_WORKSPACE:?GITHUB_WORKSPACE is not set}"

DTS="target/linux/mediatek/dts/mt7981b-qihoo-360t7.dts"
DTS_COMMON="target/linux/mediatek/dts/mt7981b-qihoo-360t7-common.dtsi"
MK="target/linux/mediatek/image/filogic.mk"

# Derive the full .config from rax3000m/config so every shared package stays in
# sync (oxidns, nikki-rs, turboacc-mtk, ...), switching only the device/U-Boot.
BASE_CONFIG="$GITHUB_WORKSPACE/rax3000m/config"
if [ -f "$BASE_CONFIG" ]; then
  sed \
    -e 's/^CONFIG_TARGET_mediatek_filogic_DEVICE_cmcc_rax3000m=y$/# CONFIG_TARGET_mediatek_filogic_DEVICE_cmcc_rax3000m is not set/' \
    -e 's/^# CONFIG_TARGET_mediatek_filogic_DEVICE_qihoo_360t7 is not set$/CONFIG_TARGET_mediatek_filogic_DEVICE_qihoo_360t7=y/' \
    -e 's/^CONFIG_TARGET_PROFILE="DEVICE_cmcc_rax3000m"$/CONFIG_TARGET_PROFILE="DEVICE_qihoo_360t7"/' \
    -e 's/^CONFIG_PACKAGE_u-boot-mt7981_cmcc_rax3000m-emmc=y$/CONFIG_PACKAGE_u-boot-mt7981_qihoo_360t7=y/' \
    -e 's/^CONFIG_PACKAGE_u-boot-mt7981_cmcc_rax3000m-nand=y$/# CONFIG_PACKAGE_u-boot-mt7981_cmcc_rax3000m-nand is not set/' \
    "$BASE_CONFIG" > .config
  echo "360T7 config: derived from rax3000m/config with 108M UBI device profile"
else
  echo "WARNING: $BASE_CONFIG missing, using 360t7/config as-is" >&2
fi

# Enable Argon theme (and its Chinese UI strings) in the firmware image itself.
# The theme's 30_luci-theme-argon uci-defaults sets luci.main.mediaurlbase to
# /luci-static/argon on first boot, so the image ships with Argon active.
sed -i \
  -e 's/^# CONFIG_PACKAGE_luci-theme-argon is not set$/CONFIG_PACKAGE_luci-theme-argon=y/' \
  -e 's/^# CONFIG_PACKAGE_luci-i18n-argon-config-zh-cn is not set$/CONFIG_PACKAGE_luci-i18n-argon-config-zh-cn=y/' \
  .config
if ! grep -q '^CONFIG_PACKAGE_luci-theme-argon=' .config; then
  echo 'CONFIG_PACKAGE_luci-theme-argon=y' >> .config
fi
echo "360T7 config: Argon theme enabled"

# Drop oxidns (and its LuCI app / Chinese strings) inherited from rax3000m/config.
sed -i \
  -e 's/^CONFIG_PACKAGE_oxidns=y$/# CONFIG_PACKAGE_oxidns is not set/' \
  -e 's/^CONFIG_PACKAGE_luci-app-oxidns=y$/# CONFIG_PACKAGE_luci-app-oxidns is not set/' \
  -e 's/^CONFIG_PACKAGE_luci-i18n-oxidns-zh-cn=y$/# CONFIG_PACKAGE_luci-i18n-oxidns-zh-cn is not set/' \
  .config
if grep -q '^CONFIG_PACKAGE_oxidns=y$' .config || \
   grep -q '^CONFIG_PACKAGE_luci-app-oxidns=y$' .config; then
  echo "ERROR: oxidns could not be disabled in .config" >&2
  exit 1
fi
echo "360T7 config: oxidns disabled"

# .config must select the 108M UBI device, NOT the 127M all-in-one UBI variant.
grep -q '^CONFIG_TARGET_mediatek_filogic_DEVICE_qihoo_360t7=y$' .config || {
  echo "ERROR: .config does not enable DEVICE_qihoo_360t7" >&2
  exit 1
}
if grep -q '^CONFIG_TARGET_mediatek_filogic_DEVICE_qihoo_360t7-ubi=y$' .config; then
  echo "ERROR: DEVICE_qihoo_360t7-ubi targets the 127M UBI U-Boot, not 108M" >&2
  exit 1
fi

# Use python3 (present on ubuntu-24.04 runners) for exact multi-line block edits.
python3 - "$DTS" "$DTS_COMMON" "$MK" <<'PY'
import re
import sys
from pathlib import Path

dts_path, dts_common_path, mk_path = (Path(p) for p in sys.argv[1:])

# Known-good DTS: qihoo,360t7 with ubi@0x580000 size 0x6c00000 (108 MiB)
DTS_108M = """// SPDX-License-Identifier: GPL-2.0-or-later OR MIT

#include "mt7981b-qihoo-360t7-common.dtsi"

/ {
	compatible = "qihoo,360t7", "mediatek,mt7981";
	model = "Qihoo 360T7";
};

&partitions {
	partition@100000 {
		label = "u-boot-env";
		reg = <0x100000 0x80000>;
		read-only;
	};

	factory: partition@180000 {
		label = "Factory";
		reg = <0x180000 0x200000>;
		read-only;
	};

	partition@380000 {
		label = "fip";
		reg = <0x380000 0x200000>;
		read-only;
	};

	partition@580000 {
		compatible = "linux,ubi";
		reg = <0x580000 0x6c00000>;
		label = "ubi";

		volumes {
			ubi_rootdisk: ubi-volume-fit {
				volname = "fit";
			};
		};
	};

	partition@7180000 {
		label = "config";
		reg = <0x7180000 0x100000>;
		read-only;
	};

	partition@7280000 {
		label = "factory";
		reg = <0x7280000 0x80000>;
		read-only;
	};

	partition@7300000 {
		label = "log";
		reg = <0x7300000 0x700000>;
		read-only;
	};
};

&wifi {
	status = "okay";

	mediatek,mtd-eeprom = <&factory 0x0>;
};
"""

# Known-good image packaging rules from chasey-dev 25.12 filogic.mk
MK_COMMON = """define Device/qihoo_360t7-common
  DEVICE_VENDOR := Qihoo
  DEVICE_DTS_DIR := ../dts
  UBINIZE_OPTS := -E 5
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  KERNEL_IN_UBI := 1
  UBOOTENV_IN_UBI := 1
  IMAGES := sysupgrade.itb
  KERNEL_INITRAMFS_SUFFIX := -recovery.itb
  KERNEL := kernel-bin | gzip
  KERNEL_INITRAMFS := kernel-bin | lzma | \\
	fit lzma $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb with-initrd | \\
	pad-to 64k
  IMAGE/sysupgrade.itb := append-kernel | \\
	fit gzip $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb external-static-with-rootfs | \\
	append-metadata
  ARTIFACTS := bl31-uboot.fip preloader.bin
endef
"""

MK_DEVICE = """define Device/qihoo_360t7
  DEVICE_MODEL := 360T7
  DEVICE_DTS := mt7981b-qihoo-360t7
  $(call Device/qihoo_360t7-common)
  ARTIFACT/bl31-uboot.fip := mt7981-bl31-uboot qihoo_360t7
  ARTIFACT/preloader.bin  := mt7981-bl2 spim-nand-ddr3-1866
endef
"""

def replace_block(text: str, name: str, replacement: str) -> str:
    pattern = re.compile(rf"^define Device/{re.escape(name)}\n.*?^endef\n", re.M | re.S)
    if not pattern.search(text):
        raise SystemExit(f"ERROR: define Device/{name} not found in {mk_path}")
    return pattern.sub(lambda _m: replacement, text, count=1)

def check_and_patch():
    changed = []

    # 1) DTS partition table
    dts = dts_path.read_text(encoding="utf-8")
    dts_ok = all(s in dts for s in (
        'compatible = "qihoo,360t7", "mediatek,mt7981";',
        'reg = <0x580000 0x6c00000>;',
        'compatible = "linux,ubi";',
        'volname = "fit";',
    ))
    if dts_ok:
        print("360T7 DTS: 108M UBI partition layout OK")
    else:
        dts_path.write_text(DTS_108M, encoding="utf-8")
        changed.append(str(dts_path))
        print("360T7 DTS: restored 108M UBI partition layout")

    # 2) DTS bootargs (fitblk root)
    common = dts_common_path.read_text(encoding="utf-8")
    if 'bootargs-append = " root=/dev/fit0 rootwait";' in common and 'rootdisk = <&ubi_rootdisk>;' in common:
        print("360T7 DTS common: fitblk bootargs OK")
    else:
        patched = common.replace(
            "\tchosen {\n",
            '\tchosen {\n\t\tbootargs-append = " root=/dev/fit0 rootwait";\n'
            "\t\trootdisk = <&ubi_rootdisk>;\n",
            1,
        )
        if patched == common:
            raise SystemExit(f"ERROR: chosen node not found in {dts_common_path}")
        dts_common_path.write_text(patched, encoding="utf-8")
        changed.append(str(dts_common_path))
        print("360T7 DTS common: restored fitblk bootargs")

    # 3) filogic.mk packaging rules
    mk = mk_path.read_text(encoding="utf-8")
    common_block = re.search(r"^define Device/qihoo_360t7-common\n(.*?)^endef\n", mk, re.M | re.S)
    device_block = re.search(r"^define Device/qihoo_360t7\n(.*?)^endef\n", mk, re.M | re.S)
    if not common_block or not device_block:
        raise SystemExit(f"ERROR: qihoo_360t7 device definitions missing in {mk_path}")

    common_ok = all(s in common_block.group(1) for s in (
        "UBINIZE_OPTS := -E 5",
        "BLOCKSIZE := 128k",
        "PAGESIZE := 2048",
        "KERNEL_IN_UBI := 1",
        "UBOOTENV_IN_UBI := 1",
        "IMAGES := sysupgrade.itb",
        "IMAGE/sysupgrade.itb :=",
        "external-static-with-rootfs",
    ))
    device_ok = all(s in device_block.group(1) for s in (
        "DEVICE_DTS := mt7981b-qihoo-360t7",
        "ARTIFACT/bl31-uboot.fip := mt7981-bl31-uboot qihoo_360t7",
        "ARTIFACT/preloader.bin  := mt7981-bl2 spim-nand-ddr3-1866",
    ))
    if common_ok and device_ok:
        print("360T7 filogic.mk: UBI/sysupgrade.itb rules OK")
    else:
        mk = replace_block(mk, "qihoo_360t7-common", MK_COMMON)
        mk = replace_block(mk, "qihoo_360t7", MK_DEVICE)
        mk_path.write_text(mk, encoding="utf-8")
        changed.append(str(mk_path))
        print("360T7 filogic.mk: restored UBI/sysupgrade.itb rules")

    if changed:
        print("Patched:", ", ".join(changed))

check_and_patch()
PY
