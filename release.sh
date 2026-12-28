#!/bin/sh
# Cut a release: build every target with the version and amarit.json stamped
# in, sign the Mac ones, write SHA256SUMS and releases.json, and publish them as a GitHub
# release; .github/workflows/npm.yml then publishes the npm package. The manifest carries earlier releases over from the last one.
#
#   ./release.sh v0.1.0
set -eu
VERSION=${1:?usage: release.sh vX.Y.Z}
DIST=dist

# The Mac binaries are signed with the project's key, so macOS takes every
# release for the same program. It is release-signing.pem (certificate then key,
# PEM) in $KEYKOSH_ROOT/keykosh, else in .keys/ here. It is self-signed, which
# Apple's codesign refuses to sign with, so rcodesign does it.
KEY=${KEYKOSH_ROOT:+$KEYKOSH_ROOT/keykosh}
KEY=${KEY:-.keys}/release-signing.pem
[ -s "$KEY" ] || { echo "no signing key at $KEY${KEYKOSH_ROOT:+; run keykosh unlock}" >&2; exit 1; }
command -v rcodesign >/dev/null || { echo "rcodesign is needed: https://github.com/indygreg/apple-platform-rs/releases" >&2; exit 1; }
ID=io.github.debkosh.keykosh
REQUIREMENT="identifier \"$ID\" and certificate leaf = H\"$(openssl x509 -in "$KEY" -outform der | shasum -a 1 | cut -d' ' -f1)\""

go vet ./... && go test ./...
rm -rf "$DIST" && mkdir -p "$DIST"
STAMP=$(amarit stamp -version "$VERSION")
for target in $(sed -n 's/.*"targets": \[\(.*\)\].*/\1/p' amarit.json | tr -d '",'); do
	GOOS=${target%/*} GOARCH=${target#*/} CGO_ENABLED=0 go build -trimpath \
		-ldflags "$STAMP" -o "$DIST/keykosh-${target%/*}-${target#*/}" .
done
echo "$REQUIREMENT" | csreq -r- -b "$DIST/requirement"
for f in "$DIST"/keykosh-darwin-*; do
	rcodesign sign --pem-file "$KEY" --timestamp-url none --binary-identifier "$ID" \
		--code-requirements-path "$DIST/requirement" "$f" >/dev/null
	codesign --verify --strict -R="$REQUIREMENT" "$f"
done
rm "$DIST/requirement"
# A binary without its stamped amarit.json never updates again: v0.2.2 shipped
# that way, stamped for amarit's new module path while go.mod had the old one.
OUT=$("$DIST/keykosh-$(go env GOOS)-$(go env GOARCH)" version 2>&1)
[ "$OUT" = "keykosh ${VERSION#v}" ] || { echo "the version or update config was not stamped in: $OUT" >&2; exit 1; }
(cd "$DIST" && shasum -a 256 keykosh-* > SHA256SUMS)
gh release download --pattern releases.json -O "$DIST/releases.json" 2>/dev/null || true
amarit release -version "$VERSION" -dist "$DIST" -out "$DIST/releases.json"

gh release create "$VERSION" "$DIST"/* --title "$VERSION" \
	--notes "$(awk -v v="## $VERSION" '$0 == v {on = 1; next} /^## / {on = 0} on' CHANGELOG.md)"
