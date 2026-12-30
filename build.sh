#!/usr/bin/env bash
# build.sh   Deja en build/ «Minutes for Mac.app» (Apple Silicon e Intel) y el DMG para compartir. Dentro va lo que distingue quién
# habla (moss.sh, solo Apple Silicon).
#
# FIRMA_LOCAL=1: además deja en build/local/ otra copia de la .app firmada con el certificado «Apple Development» del llavero, para
# que el Mac de quien la compila conserve los permisos entre versiones. Es solo para ese Mac: lleva el nombre de una persona.
#
# Con un certificado «Developer ID Application» en el llavero, firma para distribuir; y con NOTARY_PROFILE=<perfil de notarytool>,
# además notariza y grapa. Sin eso firma «ad hoc»: funciona, pero en otros Macs hay que abrirla la primera vez desde Ajustes.
# El certificado «Apple Development» no se usa nunca en lo que se reparte: lleva el nombre de una persona y no sirve para distribuir.
set -euo pipefail
D="$(cd "$(dirname "$0")" && pwd)"; source "$D/comun.sh"
APP="$D/build/Minutes for Mac.app"; DMG="$D/build/Minutes for Mac $(version).dmg"
"$D/moss.sh"

# $1: la .app. Mete el que distingue voces y sus licencias, y las de la letra. Fuera de montar(): la de la tienda no lo lleva.
con_voces() {
    cp "$D/build/minutes-speakers" "$1/Contents/Resources/"
    cp -R "$D/build/minutes-speakers-licenses" "$1/Contents/Resources/Licenses"; rm "$1/Contents/Resources/Licenses/COMMIT"
    xattr -cr "$1"
}
# $1: la .app; $2: con qué certificado («-»: ninguno); el resto, a codesign. Lo de dentro se firma antes que la app.
firmar() {
    local app="$1" id="$2"; shift 2
    codesign --force --options runtime "$@" --sign "$id" "$app/Contents/Resources/minutes-speakers"
    codesign --force --options runtime "$@" --entitlements "$D/recursos/directa.entitlements" --sign "$id" "$app"
    codesign --verify --deep --strict "$app"
}

if [ "${FIRMA_LOCAL:-}" = 1 ]; then
    LOCAL="$D/build/local/Minutes for Mac.app"
    MIO="$(identidad 'Apple Development' codesigning)"
    [ -n "$MIO" ] || { echo "No hay certificado «Apple Development» en el llavero." >&2; exit 1; }
    montar "$LOCAL"; con_voces "$LOCAL"; firmar "$LOCAL" "$MIO"
    echo "$LOCAL   (solo para este Mac: no la repartas)"
fi

montar "$APP"; con_voces "$APP"

ID="$(identidad 'Developer ID Application' codesigning)"
if [ -n "$ID" ]; then firmar "$APP" "$ID" --timestamp; else firmar "$APP" -; fi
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
