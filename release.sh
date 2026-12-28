#!/usr/bin/env bash
set -euo pipefail

tag=$(sed -nE 's/.*AssemblyFileVersion\("([0-9]+\.[0-9]+\.[0-9]+)\.[0-9]+"\).*/v\1/p' windows/Version.cs)
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
grep -Fq "## $tag " CHANGELOG.md
test "$(gh repo view --json visibility --jq .visibility)" = PUBLIC
if gh release view "$tag" >/dev/null 2>&1; then
    echo "Release $tag already exists. Choose a new version." >&2
    exit 1
fi

ipa=Zhidi-iOS.ipa
expected=$(sed -nE 's/^SHA256 = "([0-9a-f]{64})"$/\1/p' windows/install.py)
[[ "$expected" =~ ^[0-9a-f]{64}$ ]]
verify_ipa() { echo "$expected  out/$ipa" | sha256sum -c -; }

# Keep the same verified Apple build until its digest changes.
if ! (gh release download --pattern "$ipa" --dir out && verify_ipa); then
    build=$(cat apple/build-id.txt)
    [[ "$build" =~ ^[0-9]+$ ]]
    gh run download "$build" --name Zhidi-iOS --dir apple-artifact
    source_ipa=$(find apple-artifact -name 'Zhidi-unsigned.ipa' -type f)
    cp "$source_ipa" "out/$ipa"
fi
verify_ipa
unzip -tq "out/$ipa"
unzip -tq out/Zhidi-Windows-x64.zip
assets=(out/Zhidi-Windows-x64.zip "out/$ipa")
android_run=$(gh run list --workflow android.yml --branch main --status success --limit 1 --json databaseId --jq '.[0].databaseId // empty' || true)
if [[ -n "$android_run" ]]; then
    if gh run download "$android_run" --name Zhidi-Android-debug --dir android-artifact; then
        apk_src=$(find android-artifact -name '*.apk' -type f | head -n 1)
        if [[ -n "$apk_src" ]]; then
            cp "$apk_src" out/Zhidi-Android-debug.apk
            assets+=(out/Zhidi-Android-debug.apk)
        fi
    fi
fi
(cd out && sha256sum Zhidi-Windows-x64.zip "$ipa" $( [[ -f Zhidi-Android-debug.apk ]] && echo Zhidi-Android-debug.apk ) > SHA256SUMS.txt)
awk '/^## / { n++ } n==1 { print }' CHANGELOG.md > notes.md
gh release create "$tag" --target "$GITHUB_SHA" --latest --title "直递 $tag" --notes-file notes.md \
    "${assets[@]}" out/SHA256SUMS.txt
