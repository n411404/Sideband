#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIST_NAME="sideband"
PKG_ID="io.github.n411404.sideband"
BUILD_TYPE="${1:-debug}" # debug oder release

mkdir -p "${SCRIPT_DIR}/.buildozer-cache/rustup" "${SCRIPT_DIR}/.buildozer-cache/cargo" "${SCRIPT_DIR}/.buildozer-cache/android-debug-key"

echo "[*] Starte Sideband APK-Build (${BUILD_TYPE}) im Docker-Container..."
docker run --rm \
  --entrypoint /bin/bash \
  -v "${SCRIPT_DIR}:/home/user/hostcwd" \
  -v "${SCRIPT_DIR}/.buildozer-cache:/root/.buildozer" \
  -v "${SCRIPT_DIR}/.buildozer-cache/rustup:/root/.rustup" \
  -v "${SCRIPT_DIR}/.buildozer-cache/cargo:/root/.cargo" \
  -v "${SCRIPT_DIR}/.buildozer-cache/android-debug-key:/root/.android" \
  -v "${SCRIPT_DIR}/../LXST:/home/markqvist/Information/Source/LXST" \
  -w /home/user/hostcwd/sbapp \
  kivy/buildozer:latest \
  -c "
    set -euo pipefail
    export DEBIAN_FRONTEND=noninteractive
    export PATH=\"/root/.cargo/bin:\$PATH\"
    git config --global --add safe.directory '*'
    if ! command -v patchelf >/dev/null 2>&1; then
      apt-get update -qq && apt-get install -y -qq patchelf libogg-dev libopus-dev curl >/dev/null
    fi
    if ! command -v rustup >/dev/null 2>&1; then
      curl -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal >/dev/null 2>&1
    fi
    /home/user/.venv/bin/python3 -c 'import rich' 2>/dev/null || /home/user/.venv/bin/python3 -m pip install -q rich

    # Host-Tool generate_codebook für codec2 Cross-Compile bereitstellen
    if ! command -v generate_codebook >/dev/null 2>&1; then
      GEN_SRC=\$(find .buildozer/android/platform/build-arm64-v8a/build/other_builds/codec2 -name generate_codebook.c 2>/dev/null | head -n 1 || true)
      if [[ -n \"\$GEN_SRC\" ]]; then
        gcc -O2 -o /usr/local/bin/generate_codebook \"\$GEN_SRC\" -lm
      fi
    fi

    # PKG_CONFIG_PATH für opusfile (ogg.pc & opus.pc aus den gebauten Recipes, absoluter Pfad!)
    PC_DIRS=\$(find /home/user/hostcwd/sbapp/.buildozer/android/platform/build-arm64-v8a/build/other_builds -name 'ogg.pc' -o -name 'opus.pc' 2>/dev/null | xargs -r -n1 dirname | sort -u | paste -sd: -)
    if [[ -n \"\$PC_DIRS\" ]]; then
      export PKG_CONFIG_PATH=\"\${PC_DIRS}:\${PKG_CONFIG_PATH:-}\"
    fi

    # ensurepip + cython/numpy/setuptools in hostpython3 bereitstellen (für p4a master & pycodec2)
    HOSTPY=/home/user/hostcwd/sbapp/.buildozer/android/platform/build-arm64-v8a/build/other_builds/hostpython3/desktop/hostpython3/native-build/python3
    if [[ -x \"\$HOSTPY\" ]]; then
      \"\$HOSTPY\" -m pip --version >/dev/null 2>&1 || \"\$HOSTPY\" -m ensurepip --default-pip >/dev/null 2>&1 || true
      \"\$HOSTPY\" -c 'import Cython, numpy, setuptools' 2>/dev/null || \"\$HOSTPY\" -m pip install -q cython 'numpy<2' setuptools >/dev/null 2>&1 || true
    fi

    # android-root Shim für p4a master Meson-Wrapper (numpy)
    PY3_DIR=/home/user/hostcwd/sbapp/.buildozer/android/platform/build-arm64-v8a/build/other_builds/python3-libbz2/arm64-v8a__ndk_target_24/python3
    if [[ -d \"\${PY3_DIR}/android-build\" && ! -d \"\${PY3_DIR}/android-build/android-root/lib/python3.11\" ]]; then
      mkdir -p \"\${PY3_DIR}/android-build/android-root/lib/python3.11\" \"\${PY3_DIR}/android-build/android-root/include\"
      cp \"\${PY3_DIR}/android-build/build/lib.linux-aarch64-3.11/\"_sysconfigdata*.py \"\${PY3_DIR}/android-build/android-root/lib/python3.11/\" || true
      ln -sfn \"\${PY3_DIR}/Include\" \"\${PY3_DIR}/android-build/android-root/include/python3.11\"
      cp \"\${PY3_DIR}/android-build/pyconfig.h\" \"\${PY3_DIR}/Include/pyconfig.h\" || true
    fi

    # Buildozer-Workaround: build-tools;34.0.0 vorab installieren (vermeidet 38.0.0rc2 Bug)
    SDK_ROOT=/root/.buildozer/android/platform/android-sdk
    if [[ -x \"\${SDK_ROOT}/tools/bin/sdkmanager\" && ! -d \"\${SDK_ROOT}/build-tools/34.0.0\" ]]; then
      yes | \"\${SDK_ROOT}/tools/bin/sdkmanager\" --sdk_root=\"\${SDK_ROOT}\" 'build-tools;34.0.0' >/dev/null || true
    fi

    DIST_DIR=\".buildozer/android/platform/build-arm64-v8a/dists/${DIST_NAME}\"

    # 1. Prebake (erstellt dist-Verzeichnis beim ersten Build)
    if [[ ! -f \"\${DIST_DIR}/src/main/res/xml/device_filter.xml\" ]]; then
      echo '[*] Prebake-Build (erster Lauf)...'
      buildozer android ${BUILD_TYPE} || true
      if [[ -x \"\${SDK_ROOT}/tools/bin/sdkmanager\" && ! -d \"\${SDK_ROOT}/build-tools/34.0.0\" ]]; then
        yes | \"\${SDK_ROOT}/tools/bin/sdkmanager\" --sdk_root=\"\${SDK_ROOT}\" 'build-tools;34.0.0' >/dev/null || true
        buildozer android ${BUILD_TYPE} || true
      fi
    fi

    # 2. Sideband-Patches anwenden
    echo '[*] Wende Sideband-Patches an...'
    cp patches/HIDDeviceUSB.java .buildozer/android/platform/build-arm64-v8a/build/bootstrap_builds/sdl2/jni/SDL/android-project/app/src/main/java/org/libsdl/app/HIDDeviceUSB.java || true
    cp patches/HIDDeviceUSB.java \"\${DIST_DIR}/src/main/java/org/libsdl/app/HIDDeviceUSB.java\" || true
    cp patches/HIDDeviceUSB.java \"\${DIST_DIR}/jni/SDL/android-project/app/src/main/java/org/libsdl/app/HIDDeviceUSB.java\" || true

    cp patches/PythonService.java .buildozer/android/platform/python-for-android/pythonforandroid/bootstraps/common/build/src/main/java/org/kivy/android/PythonService.java || true
    cp patches/PythonService.java .buildozer/android/platform/build-arm64-v8a/build/bootstrap_builds/sdl2/src/main/java/org/kivy/android/PythonService.java || true
    cp patches/PythonService.java \"\${DIST_DIR}/src/main/java/org/kivy/android/PythonService.java\" || true

    cp patches/PythonActivity.java .buildozer/android/platform/python-for-android/pythonforandroid/bootstraps/sdl2/build/src/main/java/org/kivy/android/PythonActivity.java || true
    cp patches/PythonActivity.java .buildozer/android/platform/build-arm64-v8a/build/bootstrap_builds/sdl2/src/main/java/org/kivy/android/PythonActivity.java || true
    cp patches/PythonActivity.java \"\${DIST_DIR}/src/main/java/org/kivy/android/PythonActivity.java\" || true

    PYCODEC2=\"\${DIST_DIR}/_python_bundle__arm64-v8a/_python_bundle/site-packages/pycodec2/pycodec2.so\"
    if [[ -f \"\$PYCODEC2\" ]]; then
      patchelf --replace-needed libcodec2.so.1.2 libcodec2.so \"\$PYCODEC2\" || true
    fi

    # Fix cryptography/_rust.abi3.so: libpython3.so -> libpython3.11.so
    RUST_SO=\"\${DIST_DIR}/_python_bundle__arm64-v8a/_python_bundle/site-packages/cryptography/hazmat/bindings/_rust.abi3.so\"
    if [[ -f \"\$RUST_SO\" ]]; then
      patchelf --replace-needed libpython3.so libpython3.11.so \"\$RUST_SO\" || true
    fi

    mkdir -p \"\${DIST_DIR}/src/main/res/xml\" \"\${DIST_DIR}/templates\"
    cp patches/device_filter.xml \"\${DIST_DIR}/src/main/res/xml/\"
    cp patches/file_paths.xml \"\${DIST_DIR}/src/main/res/xml/\"
    cp patches/AndroidManifest.tmpl.xml \"\${DIST_DIR}/templates/\"
    cp patches/p4a_build.py \"\${DIST_DIR}/build.py\"

    # Paketnamen in den gepatchten Java-Dateien auf ${PKG_ID} anpassen
    find \"\${DIST_DIR}/src\" -name '*.java' -exec sed -i \"s/io\\.unsigned\\.sideband\\./${PKG_ID}./g\" {} +

    # 3. Finaler APK-Build
    echo '[*] Baue finale APK (${BUILD_TYPE})...'
    buildozer android ${BUILD_TYPE}

    # Dateirechte wieder auf den Host-User zurücksetzen
    chown -R $(id -u):$(id -g) /home/user/hostcwd/sbapp/.buildozer /home/user/hostcwd/.buildozer-cache /home/user/hostcwd/sbapp/bin 2>/dev/null || true
  "

echo
echo "[+] Fertige APK(s) in ${SCRIPT_DIR}/sbapp/bin/:"
ls -lh "${SCRIPT_DIR}/sbapp/bin/"*.apk
