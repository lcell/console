#!/usr/bin/env bash
#
# Build MinIO Console binaries for several OS/arch targets and package the
# Linux ones as .deb, .rpm and .apk, then write SHA-256 checksums.
#
# The frontend is embedded from the committed web-app/build directory
# (web-app/assets.go, //go:embed build/*), so no Node.js/yarn step is needed
# unless REBUILD_FRONTEND=1 is set.
#
# Output directory: ${DIST_DIR:-<repo>/dist}
#
# Environment variables:
#   DIST_DIR         output directory (default: <repo>/dist)
#   TARGETS          space separated GOOS/GOARCH list
#                    (default: "linux/amd64 linux/arm64 linux/ppc64le darwin/amd64 darwin/arm64 windows/amd64")
#   PKG_FORMATS      package formats to build for Linux targets (default: "deb rpm apk")
#   RELEASE_LABEL    label used in binary file names, e.g. RELEASE.2025-09-07T16-13-09Z
#                    (default: derived from git, see below)
#   PKG_VERSION      version used in package file names, e.g. 20250907161309.0.0
#                    (default: derived from the release timestamp)
#   REBUILD_FRONTEND if set to 1, rebuild web-app/build with yarn before compiling
#                    (default: 0, use the committed build)
#   NFPM             nFPM binary (default: nfpm)
#
# Release label:
#   * If HEAD is exactly on a tag named RELEASE.<YYYY-MM-DDTHH-MM-SSZ>, that tag is used.
#   * Otherwise the label is DEVELOPMENT.<commit time in UTC>.
#   The label is embedded as pkg.Version, so `console --version` shows it.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

DIST_DIR="${DIST_DIR:-${ROOT}/dist}"
TARGETS="${TARGETS:-linux/amd64 linux/arm64 linux/ppc64le darwin/amd64 darwin/arm64 windows/amd64}"
PKG_FORMATS="${PKG_FORMATS-deb rpm apk}"
REBUILD_FRONTEND="${REBUILD_FRONTEND:-0}"
NFPM="${NFPM:-nfpm}"
MODULE="github.com/minio/console"

log() { printf '==> %s\n' "$*"; }
die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

# Decide the release label.
EXACT_TAG="$(git describe --tags --exact-match HEAD 2>/dev/null || true)"
if [ -n "${RELEASE_LABEL:-}" ]; then
	LABEL="${RELEASE_LABEL}"
elif [[ "${EXACT_TAG}" =~ ^RELEASE\.[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}-[0-9]{2}-[0-9]{2}Z$ ]]; then
	LABEL="${EXACT_TAG}"
else
	LABEL="DEVELOPMENT.$(TZ=UTC git log -1 --date=format-local:%Y-%m-%dT%H-%M-%SZ --format=%cd)"
fi

# Timestamp embedded in the label, e.g. 2025-09-07T16-13-09Z
TS="${LABEL#*.}"
if [[ ! "${TS}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}-[0-9]{2}-[0-9]{2}Z$ ]]; then
	die "release label '${LABEL}' does not contain a timestamp of the form YYYY-MM-DDTHH-MM-SSZ"
fi
# Package version, same scheme as the MinIO packages, e.g. 20250907161309.0.0
PKG_VERSION="${PKG_VERSION:-$(printf '%s' "${TS}" | tr -d 'TZ-').0.0}"

COMMIT_ID="$(git rev-parse HEAD 2>/dev/null || echo dev)"
SHORT_COMMIT_ID="$(git rev-parse --short=12 HEAD 2>/dev/null || echo dev)"
RELEASE_TIME="$(TZ=UTC git log -1 --date=format-local:%Y-%m-%dT%H:%M:%SZ --format=%cd 2>/dev/null || echo '')"
# Note: go passes -ldflags split on spaces, so values must not contain spaces.
RELEASE_TAG="${EXACT_TAG:-no-tag}"

# Same flags as `make console` (-s -w, -trimpath, -tags kqueue) plus version info.
LDFLAGS="-s -w"
LDFLAGS="${LDFLAGS} -X ${MODULE}/pkg.Version=${LABEL}"
LDFLAGS="${LDFLAGS} -X ${MODULE}/pkg.ReleaseTag=${RELEASE_TAG}"
LDFLAGS="${LDFLAGS} -X ${MODULE}/pkg.ReleaseTime=${RELEASE_TIME}"
LDFLAGS="${LDFLAGS} -X ${MODULE}/pkg.CommitID=${COMMIT_ID}"
LDFLAGS="${LDFLAGS} -X ${MODULE}/pkg.ShortCommitID=${SHORT_COMMIT_ID}"

log "Release label  : ${LABEL}"
log "Package version: ${PKG_VERSION}"
log "Targets        : ${TARGETS}"
log "Output         : ${DIST_DIR}"

if [ "${REBUILD_FRONTEND}" = "1" ]; then
	log "Rebuilding frontend (web-app/build)"
	command -v yarn >/dev/null 2>&1 || die "yarn not found, cannot rebuild the frontend"
	(cd web-app && yarn install --prefer-offline && yarn build)
fi
[ -f web-app/build/index.html ] || die "web-app/build/index.html not found; the embedded frontend is missing"

rm -rf "${DIST_DIR}"
mkdir -p "${DIST_DIR}"

need_pkgs=0
for t in ${TARGETS}; do [[ "${t}" == linux/* ]] && need_pkgs=1; done
if [ "${need_pkgs}" = "1" ] && [ -n "${PKG_FORMATS}" ]; then
	command -v "${NFPM}" >/dev/null 2>&1 || die "nFPM not found (set NFPM=/path/to/nfpm or install it from https://nfpm.goreleaser.com)"
fi

for target in ${TARGETS}; do
	os="${target%%/*}"
	arch="${target##*/}"
	[ "${os}" != "${target}" ] || die "invalid target '${target}', expected GOOS/GOARCH"

	ext=""
	[ "${os}" = "windows" ] && ext=".exe"
	bin_name="console.${os}-${arch}.${LABEL}${ext}"

	log "Building ${bin_name}"
	CGO_ENABLED=0 GOOS="${os}" GOARCH="${arch}" GO111MODULE=on \
		go build -trimpath --tags=kqueue --ldflags "${LDFLAGS}" -o "${DIST_DIR}/${bin_name}" ./cmd/console

	if [ "${os}" != "linux" ] || [ -z "${PKG_FORMATS}" ]; then
		continue
	fi

	for fmt in ${PKG_FORMATS}; do
		case "${fmt}" in
		deb)
			case "${arch}" in
			amd64) parch=amd64 ;;
			arm64) parch=arm64 ;;
			ppc64le) parch=ppc64el ;;
			*) parch="${arch}" ;;
			esac
			pkg_name="console_${PKG_VERSION}_${parch}.deb"
			;;
		rpm)
			case "${arch}" in
			amd64) parch=x86_64 ;;
			arm64) parch=aarch64 ;;
			*) parch="${arch}" ;;
			esac
			pkg_name="console-${PKG_VERSION}-1.${parch}.rpm"
			;;
		apk)
			case "${arch}" in
			amd64) parch=x86_64 ;;
			arm64) parch=aarch64 ;;
			*) parch="${arch}" ;;
			esac
			pkg_name="console_${PKG_VERSION}_${parch}.apk"
			;;
		*) die "unsupported package format '${fmt}'" ;;
		esac
		log "Packaging ${pkg_name}"
		PKG_ARCH="${arch}" PKG_VERSION="${PKG_VERSION}" PKG_BINARY="${DIST_DIR}/${bin_name}" \
			"${NFPM}" package --config packaging/nfpm.yaml --packager "${fmt}" --target "${DIST_DIR}/${pkg_name}" >/dev/null
	done
done

log "Writing SHA-256 checksums"
(
	cd "${DIST_DIR}"
	files=()
	for f in *; do
		[ -f "${f}" ] || continue
		files+=("${f}")
		sha256sum "${f}" >"${f}.sha256sum"
	done
	sha256sum "${files[@]}" >sha256sums.txt
)

log "Done. Artifacts:"
ls -l "${DIST_DIR}"
