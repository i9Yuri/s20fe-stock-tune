#!/bin/bash
set -e

COMP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "${COMP_DIR}/.." && pwd)"
SDK_DIR="${ANDROID_HOME:-/home/yuri/Android/Sdk}"
BUILD_TOOLS="${SDK_DIR}/build-tools/34.0.0"
PLATFORM_JAR="${SDK_DIR}/platforms/android-34/android.jar"

AAPT2="${BUILD_TOOLS}/aapt2"
D8="${BUILD_TOOLS}/d8"
ZIPALIGN="${BUILD_TOOLS}/zipalign"
APKSIGNER="${BUILD_TOOLS}/apksigner"

BUILD_DIR="${COMP_DIR}/build"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}/res_compiled" "${BUILD_DIR}/gen" "${BUILD_DIR}/classes" "${BUILD_DIR}/dex"

"${AAPT2}" compile --dir "${COMP_DIR}/res" -o "${BUILD_DIR}/res_compiled/res.zip"
"${AAPT2}" link \
    -o "${BUILD_DIR}/unsigned_unaligned.apk" \
    -I "${PLATFORM_JAR}" \
    --manifest "${COMP_DIR}/AndroidManifest.xml" \
    --java "${BUILD_DIR}/gen" \
    "${BUILD_DIR}/res_compiled/res.zip"

"${JAVAC:-javac}" --release 8 -cp "${PLATFORM_JAR}" -d "${BUILD_DIR}/classes" \
    "${BUILD_DIR}/gen/com/antigravity/supereco/R.java" \
    "${COMP_DIR}/src/com/antigravity/supereco/"*.java

mapfile -d '' -t class_files < <(find "${BUILD_DIR}/classes" -name '*.class' -print0)
"${D8}" --min-api 26 --lib "${PLATFORM_JAR}" --output "${BUILD_DIR}/dex" "${class_files[@]}"

cp "${BUILD_DIR}/unsigned_unaligned.apk" "${BUILD_DIR}/with_dex.apk"
(cd "${BUILD_DIR}/dex" && zip -q -u "${BUILD_DIR}/with_dex.apk" classes.dex)

"${ZIPALIGN}" -f -p 4 "${BUILD_DIR}/with_dex.apk" "${BUILD_DIR}/aligned.apk"

KEYSTORE="${COMP_DIR}/supereco-debug.jks"
if [ ! -f "${KEYSTORE}" ]; then
    keytool -genkeypair -v -keystore "${KEYSTORE}" -storepass android -alias supereco \
        -keypass android -keyalg RSA -keysize 2048 -validity 10000 \
        -dname "CN=Antigravity, OU=S20FE, O=Local, L=SP, ST=SP, C=BR" >/dev/null 2>&1
fi

OUT_APK="${REPO_DIR}/SuperEcoTile.apk"
"${APKSIGNER}" sign --ks "${KEYSTORE}" --ks-pass pass:android --key-pass pass:android \
    --out "${OUT_APK}" "${BUILD_DIR}/aligned.apk"

"${APKSIGNER}" verify "${OUT_APK}"
echo "APK compilado e assinado: ${OUT_APK}"
