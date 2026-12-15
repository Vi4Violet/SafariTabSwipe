#!/bin/bash
# Construit SafariTabSwipe.app dans ./build
# Usage : ./build.sh                    → construit l'app
#         ./build.sh --install          → construit et copie dans /Applications
#         ./build.sh --minor [--install] → petite mise à jour : vX.Y → vX.(Y+1)
#         ./build.sh --major [--install] → gros ajout        : vX.Y → v(X+1).0
# La version est stockée dans le fichier VERSION.
set -euo pipefail
cd "$(dirname "$0")"

INSTALL=0
BUMP=""
for arg in "$@"; do
    case "$arg" in
        --install) INSTALL=1 ;;
        --minor)   BUMP="minor" ;;
        --major)   BUMP="major" ;;
        *) echo "Option inconnue : $arg"; exit 1 ;;
    esac
done

[[ -f VERSION ]] || echo "1.0" > VERSION
VERSION=$(tr -d '[:space:]' < VERSION)
MAJOR=${VERSION%%.*}
MINOR=${VERSION#*.}
case "$BUMP" in
    minor) MINOR=$((MINOR + 1)) ;;
    major) MAJOR=$((MAJOR + 1)); MINOR=0 ;;
esac
VERSION="$MAJOR.$MINOR"
echo "$VERSION" > VERSION
echo "→ Version v$VERSION"

NAME="SafariTabSwipe"
BUNDLE_ID="com.local.safaritabswipe"
APP="build/$NAME.app"
CERT_NAME="SafariTabSwipe Local"

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "→ Compilation (Apple Silicon + Intel)…"
swiftc -O -target arm64-apple-macos13.0  main.swift -o build/bin-arm64
swiftc -O -target x86_64-apple-macos13.0 main.swift -o build/bin-x86_64
lipo -create build/bin-arm64 build/bin-x86_64 -output "$APP/Contents/MacOS/$NAME"
rm build/bin-arm64 build/bin-x86_64

echo "→ Icône…"
ICON_KEY=""
if swiftc -O make_icon.swift -o build/make_icon 2>/dev/null \
   && mkdir -p build/AppIcon.iconset \
   && build/make_icon build/AppIcon.iconset \
   && iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"; then
    ICON_KEY="<key>CFBundleIconFile</key> <string>AppIcon</string>"
else
    echo "  (icône ignorée, l'app utilisera l'icône par défaut)"
fi
rm -rf build/make_icon build/AppIcon.iconset

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>               <string>$NAME</string>
    <key>CFBundleDisplayName</key>        <string>$NAME</string>
    <key>CFBundleExecutable</key>         <string>$NAME</string>
    <key>CFBundleIdentifier</key>         <string>$BUNDLE_ID</string>
    <key>CFBundlePackageType</key>        <string>APPL</string>
    <key>CFBundleShortVersionString</key> <string>$VERSION</string>
    <key>CFBundleVersion</key>            <string>$VERSION</string>
    <key>LSMinimumSystemVersion</key>     <string>13.0</string>
    <key>LSUIElement</key>                <true/>
    <key>NSHumanReadableCopyright</key>   <string>Usage personnel</string>
    <key>NSAppleEventsUsageDescription</key> <string>SafariTabSwipe remembers the starting tab so it can return to it exactly at the end of a preview.</string>
    <key>CFBundleDevelopmentRegion</key>  <string>en</string>
    <key>CFBundleLocalizations</key>      <array><string>en</string><string>fr</string></array>
    $ICON_KEY
</dict>
</plist>
PLIST

# Texte de la demande d'autorisation « Automatisation » (suit la langue du système)
mkdir -p "$APP/Contents/Resources/fr.lproj" "$APP/Contents/Resources/en.lproj"
cat > "$APP/Contents/Resources/fr.lproj/InfoPlist.strings" <<'STRINGS'
"NSAppleEventsUsageDescription" = "SafariTabSwipe mémorise l'onglet de départ pour y revenir exactement à la fin de l'aperçu.";
STRINGS
cat > "$APP/Contents/Resources/en.lproj/InfoPlist.strings" <<'STRINGS'
"NSAppleEventsUsageDescription" = "SafariTabSwipe remembers the starting tab so it can return to it exactly at the end of a preview.";
STRINGS

# --- Certificat de signature local et stable ---------------------------------
# Avec une signature ad hoc, macOS oublie l'autorisation Accessibilité à chaque
# recompilation. Un certificat auto-signé qui ne change pas règle ce problème.
create_cert() {
    echo "→ Création du certificat « $CERT_NAME » dans ton trousseau (une seule fois)…"
    local tmp
    tmp=$(mktemp -d)
    cat > "$tmp/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $CERT_NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
        -keyout "$tmp/key.pem" -out "$tmp/cert.pem" -config "$tmp/cert.cnf" >/dev/null 2>&1
    /usr/bin/openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" \
        -name "$CERT_NAME" -out "$tmp/id.p12" -passout pass:safaritabswipe >/dev/null 2>&1
    security import "$tmp/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" \
        -P safaritabswipe -T /usr/bin/codesign >/dev/null
    rm -rf "$tmp"
}

has_cert() { security find-identity -p codesigning 2>/dev/null | grep -q "$CERT_NAME"; }

if ! has_cert; then
    create_cert || true
fi

if has_cert; then
    echo "→ Signature avec « $CERT_NAME »…"
    echo "  (si macOS demande l'accès au trousseau, clique « Toujours autoriser »)"
    codesign --force --deep --sign "$CERT_NAME" "$APP"
else
    echo "→ Certificat indisponible : signature ad hoc (il faudra réautoriser l'Accessibilité après chaque mise à jour)."
    codesign --force --deep --sign - "$APP"
fi

if [[ "$INSTALL" == 1 ]]; then
    echo "→ Installation dans /Applications…"
    pkill -x "$NAME" 2>/dev/null || true
    sleep 0.5
    rm -rf "/Applications/$NAME.app"
    cp -R "$APP" /Applications/
    open "/Applications/$NAME.app"
    echo "✓ v$VERSION installée et lancée : /Applications/$NAME.app"
else
    echo "✓ v$VERSION construite : $APP   (lance ./build.sh --install pour l'installer)"
fi
