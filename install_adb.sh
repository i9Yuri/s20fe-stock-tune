#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ZIP_FILE=$(ls -1t "${SCRIPT_DIR}/dist"/s20fe-stock-tune-*.zip | head -n1)
APK_FILE="${SCRIPT_DIR}/dist/SuperEcoTile.apk"

echo "Aguardando Galaxy S20 FE via ADB..."
adb wait-for-device

echo "Enviando módulo para /data/local/tmp/mod.zip..."
adb push "${ZIP_FILE}" /data/local/tmp/mod.zip

echo "Instalando módulo no Magisk..."
adb shell "su -c 'magisk --install-module /data/local/tmp/mod.zip && rm -f /data/local/tmp/mod.zip'"

if [ -f "${APK_FILE}" ]; then
    echo "Instalando Quick Settings Tile (SuperEcoTile.apk)..."
    adb install -r "${APK_FILE}"
fi

echo ""
echo "Instalação concluída!"
echo "Reinicie o aparelho (adb reboot) para ativar o módulo v5.0."
echo "Depois, puxe a barra de notificações > Editar botões > adicione 'Super Eco'."
