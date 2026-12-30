# Lo que usa build.sh: compilar para las dos arquitecturas y montar el .app sin firmar en $1.
montar() {
    local app="$1" b="$D/build/obj" a
    rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$b"
    for a in arm64 x86_64; do
        swiftc -swift-version 5 -O -whole-module-optimization -module-name MinutesForMac -target "$a-apple-macos14.2" "$D"/Sources/*.swift -o "$b/$a"
    done
    lipo -create "$b/arm64" "$b/x86_64" -output "$app/Contents/MacOS/Minutes for Mac"
    strip -x "$app/Contents/MacOS/Minutes for Mac"
    cp "$D/recursos/Info.plist" "$app/Contents/Info.plist"
    cp "$D/recursos/AppIcon.icns" "$D/recursos/PrivacyInfo.xcprivacy" "$D"/recursos/fuentes/* "$app/Contents/Resources/"
    printf 'APPL????' > "$app/Contents/PkgInfo"
    xattr -cr "$app"
}
# El primer certificado cuyo nombre empieza por $1, si hay. $2: la política (codesigning; vacía para los de instalador).
identidad() { security find-identity -v ${2:+-p "$2"} | sed -n "s/.*\"\($1: .*\)\"/\1/p" | head -1; }
version() { /usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$D/recursos/Info.plist"; }
