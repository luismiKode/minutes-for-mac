#!/usr/bin/env bash
# build.sh   Deja en build/ «Minutes for Mac.app» (Apple Silicon e Intel) y el DMG para compartir.
#
# Con un certificado «Developer ID Application» en el llavero, firma para distribuir; y con NOTARY_PROFILE=<perfil de notarytool>,
# además notariza y grapa. Sin eso firma «ad hoc»: funciona, pero en otros Macs hay que abrirla la primera vez desde Ajustes.
# El certificado «Apple Development» no se usa nunca: lleva el nombre de una persona y no sirve para distribuir.
set -euo pipefail
D="$(cd "$(dirname "$0")" && pwd)"; source "$D/comun.sh"
APP="$D/build/Minutes for Mac.app"; DMG="$D/build/Minutes for Mac $(version).dmg"
montar "$APP"

ID="$(identidad 'Developer ID Application' codesigning)"
if [ -n "$ID" ]; then
    codesign --force --options runtime --timestamp --entitlements "$D/recursos/directa.entitlements" --sign "$ID" "$APP"
else
    codesign --force --options runtime --entitlements "$D/recursos/directa.entitlements" --sign - "$APP"
fi
codesign --verify --deep --strict "$APP"
if [ -n "$ID" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
    ditto -c -k --keepParent "$APP" "$D/build/notariar.zip"
    xcrun notarytool submit "$D/build/notariar.zip" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"; rm "$D/build/notariar.zip"
fi

# El DMG: la app, el atajo a Aplicaciones, las instrucciones y el icono del volumen. Sin pasar por el Finder: no abre ventanas.
T="$(mktemp -d "$D/build/dmg.XXXX")"; trap 'rm -rf "$T"' EXIT
mkdir "$T/v"; ditto "$APP" "$T/v/Minutes for Mac.app"; ln -s /Applications "$T/v/Applications"
if [ -z "$ID" ] || [ -z "${NOTARY_PROFILE:-}" ]; then cp "$D/recursos/How to open.txt" "$T/v/"; fi
hdiutil create -quiet -fs HFS+ -format UDRW -volname "Minutes for Mac" -srcfolder "$T/v" "$T/rw.dmg"
mkdir "$T/m"; hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$T/m" "$T/rw.dmg"
cp "$D/recursos/AppIcon.icns" "$T/m/.VolumeIcon.icns"; xcrun SetFile -a C "$T/m"
hdiutil detach -quiet "$T/m"
rm -f "$DMG"; hdiutil convert -quiet "$T/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG"
if [ -n "$ID" ]; then codesign --timestamp --sign "$ID" "$DMG"; fi
if [ -n "$ID" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait && xcrun stapler staple "$DMG"
fi

echo "$APP"; echo "$DMG"
if [ -z "$ID" ]; then
    echo "AVISO: sin certificado «Developer ID Application». Firma ad hoc: en otros Macs, la primera vez, Ajustes > Privacidad y seguridad > Abrir igualmente; y cada versión nueva vuelve a pedir los permisos." >&2
elif [ -z "${NOTARY_PROFILE:-}" ]; then
    echo "AVISO: firmada pero sin notarizar (falta NOTARY_PROFILE): macOS la bloqueará al descargarla." >&2
fi
