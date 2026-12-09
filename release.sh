#!/bin/bash
set -Eeuo pipefail
# If anything fails without its own message, say where instead of just stopping.
trap 'echo; echo "❌ Stopped unexpectedly at line $LINENO: $BASH_COMMAND"' ERR

# ============================================================================
# BrowserLink release script
# ============================================================================
# You build and export BrowserLink.app in Xcode; this does the rest:
#   1. Zip the app
#   2. Release notes (opens your editor)
#   3. Sparkle: sign the zip and add it to appcast.xml
#   4. README: add the version to the support table
#   5. Commit, then publish the GitHub Release and push
#
# USAGE:
#   ./release.sh
#
# It asks for the app and the version. (You can still pass them directly:
#   ./release.sh 2.0.0 /path/to/BrowserLink.app)
#
# Needs: git, gh (logged in: gh auth login), and your Sparkle private key in
# the login keychain (the same one generate_keys made).
# ============================================================================

# Work from the repo root (the folder this script lives in), so it can be run
# from anywhere and git commit/push act on the right repo.
cd "$(dirname "${BASH_SOURCE[0]}")"
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "❌ release.sh must live inside the BrowserLink git repo."; exit 1; }

# ---- Helpers ----
step() { echo; echo "▶ $1"; }
fail() { echo "   ❌ $1"; exit 1; }
ok() { echo "   ✅ $1"; }
ask() {  # ask "Question" "default" -> answer in $REPLY_TEXT
    local prompt="$1" default="${2:-}"
    if [ -n "$default" ]; then read -r -p "$prompt [$default]: " REPLY_TEXT; REPLY_TEXT="${REPLY_TEXT:-$default}"
    else read -r -p "$prompt: " REPLY_TEXT; fi
}

echo "BrowserLink release"

# ---- Check your setup (before asking anything) ----
step "Checking everything is ready"
command -v gh >/dev/null || fail "Install the GitHub CLI: brew install gh"
gh auth status >/dev/null 2>&1 || fail "Not logged in to GitHub. Run: gh auth login"
REPO="$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null)" || fail "Could not find the GitHub repo for this folder."
ok "GitHub: logged in, repo $REPO"

[ "$(git rev-parse --abbrev-ref HEAD)" = "main" ] || fail "Switch to main first."
git fetch origin main --quiet || fail "Could not reach GitHub."
[ -z "$(git rev-list HEAD..origin/main)" ] || fail "GitHub has changes you don't have yet. Run: git pull"
LEFT_ALONE=0
if [ -n "$(git status --porcelain)" ]; then
    echo "   You have changes that aren't committed:"
    git status --short | sed 's/^/     /'
    echo "   [l] Leave them alone (the release commit will only hold the release files)"
    echo "   [c] Commit all of them now, as part of this release"
    echo "   [q] Quit"
    read -r -p "   Choose [l/c/q]: " choice
    case "${choice:-l}" in
        c) ask "   Commit message" "Update BrowserLink"
           git add -A
           git commit -q -m "$REPLY_TEXT" ;;
        l) LEFT_ALONE=1
           if ! git diff --quiet -- appcast.xml README.md || ! git diff --cached --quiet -- appcast.xml README.md; then
               echo "   ⚠️  appcast.xml or README.md has your own edits; they will be included in the release commit."
           fi ;;
        *) echo "Cancelled."; exit 0 ;;
    esac
fi
if [ "$LEFT_ALONE" = 1 ]; then ok "Git: on main (your other changes are left alone)"
else ok "Git: on main, nothing left uncommitted"; fi

[ -f appcast.xml ] || fail "appcast.xml not found in the repo root."
[ -f README.md ] || fail "README.md not found in the repo root."
ok "appcast.xml and README.md found"

# Find your own copy of Sparkle's tools (no downloading). Set SPARKLE_BIN to
# the folder holding generate_appcast to skip the search.
find_sparkle_bin() {
    local dir
    for dir in "${SPARKLE_BIN:-}" /tmp/sparkle-tools/bin "$HOME/.sparkle/bin" \
               "$(dirname "$(command -v generate_appcast 2>/dev/null || true)")"; do
        [ -n "$dir" ] && [ -x "$dir/generate_appcast" ] && { echo "$dir"; return; }
    done
    # Xcode keeps Sparkle's tools inside its Swift package artifacts.
    ls -dt "$HOME"/Library/Developer/Xcode/DerivedData/*/SourcePackages/artifacts/sparkle/Sparkle/bin \
           "$HOME"/Downloads/Sparkle*/bin 2>/dev/null | while read -r dir; do
        [ -x "$dir/generate_appcast" ] && { echo "$dir"; break; }
    done || true
    return 0
}
SPARKLE_BIN="$(find_sparkle_bin | head -n 1 || true)"
if [ -z "$SPARKLE_BIN" ]; then
    ask "   Where is your Sparkle tools folder (the one containing generate_appcast)?"
    SPARKLE_BIN="${REPLY_TEXT/#\~/$HOME}"
fi
[ -x "$SPARKLE_BIN/generate_appcast" ] || fail "generate_appcast not found in $SPARKLE_BIN"
KEYCHAIN_KEY="$("$SPARKLE_BIN/generate_keys" -p 2>/dev/null || true)"
[ -n "$KEYCHAIN_KEY" ] || fail "No Sparkle signing key in your keychain (generate_keys found none)."
ok "Sparkle tools ($SPARKLE_BIN) and signing key ready"

# ---- Questions ----
echo
APP="${2:-}"
if [ -z "$APP" ]; then
    # Look in the usual places for an exported app, newest first.
    GUESS="$(ls -dt "$HOME"/Desktop/BrowserLink.app "$HOME"/Desktop/*/BrowserLink.app \
        "$HOME"/Downloads/BrowserLink.app 2>/dev/null | head -n 1 || true)"
    echo "Export BrowserLink.app from Xcode first (Product > Archive > Distribute App > Copy App)."
    ask "Path to BrowserLink.app (you can drag it into this window)" "$GUESS"
    APP="$REPLY_TEXT"
fi
# Dragging a file into Terminal adds quotes or backslashes; tidy those up.
APP="${APP//\\ / }"; APP="${APP%\'}"; APP="${APP#\'}"; APP="${APP%\"}"; APP="${APP#\"}"; APP="${APP/#\~/$HOME}"; APP="${APP%/}"
PLIST="$APP/Contents/Info.plist"
[ -f "$PLIST" ] || fail "That is not an app: $APP"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST" 2>/dev/null || fail "'$1' is missing from the app's Info.plist"; }

DETECTED="$(plist CFBundleShortVersionString)"
VERSION="${1:-}"
if [ -z "$VERSION" ]; then
    ask "Version to release" "$DETECTED"
    VERSION="$REPLY_TEXT"
fi
VERSION="${VERSION#v}"
TAG="v$VERSION"

echo
echo "What kind of release is this?"
echo "  [1] Release (stable): everyone gets it"
echo "  [2] RC (release candidate): only users on the RC or Beta channel"
echo "  [3] Beta: only users on the Beta channel"
read -r -p "Choose [1/2/3]: " kind
case "$kind" in
    1) CHANNEL=""; KIND_NAME="release" ;;
    2) CHANNEL="rc"; KIND_NAME="rc" ;;
    3) CHANNEL="beta"; KIND_NAME="beta" ;;
    *) echo "Cancelled."; exit 0 ;;
esac

# Keep the version name and the kind in step with each other.
case "$KIND_NAME" in
    release) case "$VERSION" in *-*) fail "A release version can't have a suffix like -rc or -beta (you chose $VERSION)." ;; esac ;;
    rc)      case "$VERSION" in *-rc*) ;; *) fail "An RC version must look like 2.0.0-rc.1 (you chose $VERSION)." ;; esac ;;
    beta)    case "$VERSION" in *-beta*) ;; *) fail "A beta version must look like 2.0.0-beta.1 (you chose $VERSION)." ;; esac ;;
esac
FOLDER="releases/$TAG"
ZIP="$FOLDER/BrowserLink-$TAG.zip"
NOTES="$FOLDER/notes.md"

# ---- Check the app and version ----
step "Checking the app"
BUILD="$(plist CFBundleVersion)"
MIN_OS="$(plist LSMinimumSystemVersion)"
APP_KEY="$(plist SUPublicEDKey 2>/dev/null || true)"

[ "$DETECTED" = "$VERSION" ] || fail "The app says version $DETECTED but you chose $VERSION. Bump the version in Xcode, rebuild, and try again."
if git rev-parse "$TAG" >/dev/null 2>&1 || gh release view "$TAG" >/dev/null 2>&1; then
    fail "$TAG already exists."
fi
grep -q "<sparkle:shortVersionString>$VERSION<" appcast.xml && fail "appcast.xml already lists $VERSION."
HIGHEST="$(grep -o '<sparkle:version>[0-9]*' appcast.xml | sed 's/.*>//' | sort -n | tail -n 1 || true)"
[ "$BUILD" -gt "${HIGHEST:-0}" ] 2>/dev/null || fail "Build number $BUILD must be higher than the last release ($HIGHEST). Raise it in Xcode and rebuild."
[ "$APP_KEY" = "$KEYCHAIN_KEY" ] || fail "The app's Sparkle public key doesn't match the key in your keychain, so updates would be rejected."
[ -d "$APP/Contents/Frameworks/Sparkle.framework" ] || fail "Sparkle.framework is missing from the app."
ok "Version $VERSION, build $BUILD (last release: $HIGHEST), needs macOS $MIN_OS"
ok "Signing key matches"
if codesign --verify --deep "$APP" >/dev/null 2>&1; then ok "Code signature valid"
else echo "   ⚠️  The app is unsigned or its signature doesn't verify (fine for a non-notarised release)."; fi

echo
echo "Ready to release BrowserLink $VERSION from:"
echo "  $APP"
echo "  Kind: $KIND_NAME${CHANNEL:+ (stable users will NOT be offered it)}"
read -r -p "Type \"$KIND_NAME\" to confirm, or anything else to cancel: " go
[ "$go" = "$KIND_NAME" ] || { echo "Cancelled."; exit 0; }

# ---- 1. Zip ----
step "1/5 Zipping"
mkdir -p "$FOLDER"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
echo "   $ZIP ($(du -h "$ZIP" | cut -f1))"

# ---- 2. Release notes ----
step "2/5 Release notes"
if [ ! -f "$NOTES" ]; then
    cat > "$NOTES" <<NOTESEOF
# Version $VERSION

**New features:**
-

**Changed:**
-

**Fixed:**
-
NOTESEOF
fi
"${EDITOR:-nano}" "$NOTES"
[ -s "$NOTES" ] || { echo "❌ Notes are empty."; exit 1; }

# ---- 3. Sparkle appcast ----
step "3/5 Signing for Sparkle and updating appcast.xml"
# generate_appcast signs the zip (using your keychain key) and writes the item.
# It runs in a scratch folder holding only the new zip, the notes and a copy of
# the current appcast, so it adds to the existing entries instead of rebuilding.
SCRATCH="$(mktemp -d)"
trap 'rm -rf "$SCRATCH"' EXIT
cp appcast.xml "$SCRATCH/appcast.xml"
cp "$ZIP" "$SCRATCH/"
cp "$NOTES" "$SCRATCH/BrowserLink-$TAG.md"
"$SPARKLE_BIN/generate_appcast" \
    --maximum-versions 0 \
    --download-url-prefix "https://github.com/$REPO/releases/download/$TAG/" \
    --release-notes-url-prefix "https://raw.githubusercontent.com/$REPO/main/$FOLDER/" \
    "$SCRATCH"

# generate_appcast names the notes after the zip; ours is called notes.md.
sed -i '' "s#BrowserLink-$TAG.md#notes.md#" "$SCRATCH/appcast.xml"

# RC and beta entries get a channel tag, so stable users are never offered them.
if [ -n "$CHANNEL" ]; then
    python3 - "$SCRATCH/appcast.xml" "$VERSION" "$CHANNEL" <<'PYEOF'
import sys
path, version, channel = sys.argv[1:4]
text = open(path, encoding="utf-8").read()
marker = f"<sparkle:shortVersionString>{version}</sparkle:shortVersionString>"
if marker not in text:
    sys.exit("new version not found in appcast")
text = text.replace(marker, marker + f"\n            <sparkle:channel>{channel}</sparkle:channel>", 1)
open(path, "w", encoding="utf-8").write(text)
PYEOF
fi

# Safety check: the new version is there once and no old version was lost.
[ "$(grep -c "<sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>" "$SCRATCH/appcast.xml")" = "1" ] \
    || { echo "❌ The new version is not in the generated appcast. appcast.xml was left alone."; exit 1; }
for old in $(grep -o "<sparkle:shortVersionString>[^<]*" appcast.xml | sed 's/.*>//'); do
    grep -q "<sparkle:shortVersionString>$old<" "$SCRATCH/appcast.xml" \
        || { echo "❌ generate_appcast dropped version $old. appcast.xml was left alone."; exit 1; }
done
cp "$SCRATCH/appcast.xml" appcast.xml
echo "   appcast.xml updated"

# ---- 4. README ----
step "4/5 Updating the README support table"
if [ -n "$CHANNEL" ]; then
    echo "   Skipped (pre-release)"
else
python3 - "$VERSION" <<'PYEOF'
import re, sys
version = sys.argv[1]
text = open("README.md", encoding="utf-8").read()
if re.search(rf"^\| {re.escape(version)}\b", text, re.M):
    print("   Already listed; skipped")
else:
    text = text.replace(" (latest) |", " |", 1)
    # Insert under the "Version" table's separator line (not the symbol legend).
    header = re.search(r"^\| Version .*\n\|[ -|]+\n", text, re.M)
    if not header:
        sys.exit("   Could not find the version table in README.md")
    text = text[:header.end()] + f"| {version} (latest) | ✅ | ✅ | 🟣 |\n" + text[header.end():]
    open("README.md", "w", encoding="utf-8").write(text)
    print(f"   Added {version} (latest)")
PYEOF
fi

# ---- 5. Commit and publish ----
step "5/5 Review"
git add "$FOLDER" appcast.xml README.md
echo "Release commit will contain:"
git diff --cached --name-only -- "$FOLDER" appcast.xml README.md | sed 's/^/  /'
echo
echo "This will publish $TAG as a $(echo "$KIND_NAME" | tr '[:lower:]' '[:upper:]') to your users."
read -r -p "Type \"$KIND_NAME\" to commit, push and publish: " answer
[ "$answer" = "$KIND_NAME" ] || { echo "Cancelled. Nothing was pushed (release files are staged; run 'git reset' to unstage)."; exit 0; }

git commit -m "Release $VERSION" -- "$FOLDER" appcast.xml README.md
# A draft first, so the zip is uploaded before the appcast points to it.
gh release create "$TAG" "$ZIP" --draft --target main \
    --title "BrowserLink $VERSION" --notes-file "$NOTES" \
    ${CHANNEL:+--prerelease}
git push origin main
gh release edit "$TAG" --draft=false ${CHANNEL:+--latest=false}

echo
echo "🎉 BrowserLink $VERSION is live:"
gh release view "$TAG" --json url -q .url
