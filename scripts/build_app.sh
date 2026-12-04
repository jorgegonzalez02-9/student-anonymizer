#!/bin/bash
# Compila la app y crea «Anonimizador de Alumnos.app» en la carpeta del proyecto.
#
#   ./scripts/build_app.sh             universal (Intel y chip Apple), firma local
#   ./scripts/build_app.sh --native    solo para este Mac (más rápido)
#
# Para repartirla a otros Macs sin avisos de seguridad hace falta una cuenta de desarrollador
# de Apple (de pago) con un certificado «Developer ID Application»:
#
#   SIGN_IDENTITY="Developer ID Application: …" NOTARY_PROFILE="mi-perfil" ./scripts/build_app.sh
#
# El perfil se crea una vez con: xcrun notarytool store-credentials mi-perfil
set -euo pipefail
cd "$(dirname "$0")/.."

ARCHS=(--arch arm64 --arch x86_64)
[ "${1:-}" = "--native" ] && ARCHS=()

python3 scripts/localize.py

echo "→ Compilando (release)…"
swift build -c release --product Anonimizador ${ARCHS[@]+"${ARCHS[@]}"}
BIN="$(swift build -c release --show-bin-path ${ARCHS[@]+"${ARCHS[@]}"})/Anonimizador"

[ -f Resources/AppIcon.icns ] || swift scripts/make_icon.swift

APP="Anonimizador de Alumnos.app"
# Se monta aparte y solo se sustituye la app anterior si todo ha ido bien.
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
echo "→ Empaquetando $APP…"
mkdir -p "$STAGE/$APP/Contents/MacOS" "$STAGE/$APP/Contents/Resources"
cp "$BIN" "$STAGE/$APP/Contents/MacOS/Anonimizador"
strip -x "$STAGE/$APP/Contents/MacOS/Anonimizador"
cp Resources/Info.plist "$STAGE/$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$STAGE/$APP/Contents/Resources/AppIcon.icns"
python3 scripts/localize.py "$STAGE/$APP/Contents/Resources" > /dev/null

if [ -n "${SIGN_IDENTITY:-}" ]; then
  echo "→ Firmando con tu certificado…"
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$STAGE/$APP"
else
  # Firma local (ad hoc): se abre sin avisos en este Mac.
  codesign --force --sign - "$STAGE/$APP"
fi
codesign --verify --strict "$STAGE/$APP"

if [ -n "${SIGN_IDENTITY:-}" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
  echo "→ Enviando a Apple para notarizar…"
  ditto -c -k --keepParent "$STAGE/$APP" "$STAGE/notary.zip"
  xcrun notarytool submit "$STAGE/notary.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$STAGE/$APP"
fi

rm -rf "$APP"
ditto "$STAGE/$APP" "$APP"
mkdir -p dist
rm -f "dist/Anonimizador-de-Alumnos.zip"
ditto -c -k --keepParent "$APP" "dist/Anonimizador-de-Alumnos.zip"
echo "✓ Listo: $(pwd)/$APP ($(lipo -archs "$APP/Contents/MacOS/Anonimizador"))"
echo "  Arrástrala a Aplicaciones. Para llevarla a otro Mac: dist/Anonimizador-de-Alumnos.zip"
