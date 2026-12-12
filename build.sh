#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUTPUT_DIR="${SCRIPT_DIR}/dist"
VERSION=$(grep "version=" "${SCRIPT_DIR}/module.prop" | cut -d= -f2)
ZIP_NAME="s20fe-stock-tune-${VERSION}.zip"

mkdir -p "${OUTPUT_DIR}"
rm -f "${OUTPUT_DIR}/${ZIP_NAME}"

# Compila o companion APK do Quick Settings Tile
bash "${SCRIPT_DIR}/companion/build_apk.sh"
cp "${SCRIPT_DIR}/SuperEcoTile.apk" "${OUTPUT_DIR}/SuperEcoTile.apk"

chmod 755 "${SCRIPT_DIR}/service.sh"
chmod 755 "${SCRIPT_DIR}/uninstall.sh"
chmod 755 "${SCRIPT_DIR}/super_eco.sh"
chmod 755 "${SCRIPT_DIR}/action.sh"
chmod 755 "${SCRIPT_DIR}/wifi_roam.sh"
chmod 755 "${SCRIPT_DIR}/META-INF/com/google/android/update-binary"

cd "${SCRIPT_DIR}"
zip -r -9 "${OUTPUT_DIR}/${ZIP_NAME}" module.prop system.prop customize.sh service.sh uninstall.sh super_eco.sh action.sh wifi_roam.sh tune_control.sh side_key.sh battery_track.sh SuperEcoTile.apk META-INF -x "*.git*"

echo "Pacote flashável gerado com sucesso:"
echo "-> ${OUTPUT_DIR}/${ZIP_NAME}"
echo "-> ${OUTPUT_DIR}/SuperEcoTile.apk"
