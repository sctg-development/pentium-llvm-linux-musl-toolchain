#!/usr/bin/env bash
# Consistency checks that do not need a build (fast CI gate).
#
# Usage: scripts/check-pins.sh [TAG]
#
# * The pinned versions must agree with the URLs and the major number they
#   are used with: a version bumped in one place only would download one
#   release and label the bundle with another.
# * The clang .cfg files and the activation scripts hard-code the target
#   triple; they must match toolchain/versions.env.
# * With TAG (e.g. v1.2.3, as given by a release): the tag must equal the
#   VERSION file and CHANGELOG.md must have a section for it, so that a
#   release can never be cut with stale metadata or empty release notes.

set -euo pipefail

# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
load_versions

# LLVM: version, major and the URL (twice: directory and file name).
[ "${LLVM_VERSION%%.*}" = "$LLVM_MAJOR" ] \
  || die "LLVM_MAJOR=$LLVM_MAJOR does not match LLVM_VERSION=$LLVM_VERSION"
case "$LLVM_SRC_URL" in
  *"llvmorg-$LLVM_VERSION/llvm-project-$LLVM_VERSION.src.tar.xz") ;;
  *) die "LLVM_SRC_URL does not point at LLVM_VERSION=$LLVM_VERSION" ;;
esac
case "$MUSL_SRC_URL" in
  *"/musl-$MUSL_VERSION.tar.gz") ;;
  *) die "MUSL_SRC_URL does not point at MUSL_VERSION=$MUSL_VERSION" ;;
esac
# The signature is stored in the repository: a new musl needs its own file, and
# forgetting it would only show after the LLVM builds.
for file in "musl-$MUSL_VERSION.tar.gz.asc" musl.pub; do
  [ -f "$REPO_ROOT/toolchain/musl/$file" ] || die "missing toolchain/musl/$file"
done
case "$LINUX_SRC_URL" in
  *"/linux-$LINUX_VERSION.tar.xz") ;;
  *) die "LINUX_SRC_URL does not point at LINUX_VERSION=$LINUX_VERSION" ;;
esac
# A sha256 is exactly 64 hex digits; catch a truncated paste.
for var in LLVM_SRC_SHA256 MUSL_SRC_SHA256 LINUX_SRC_SHA256; do
  echo "${!var}" | grep -Eq '^[0-9a-f]{64}$' || die "$var is not a sha256 digest"
done

# The triple appears in the .cfg file names, the wrappers and the env scripts.
for file in "bundle-files/$TARGET_TRIPLE-clang.cfg" "bundle-files/$TARGET_TRIPLE-clang++.cfg"; do
  [ -f "$REPO_ROOT/$file" ] || die "missing $file for target $TARGET_TRIPLE"
  grep -q -- "--target=$TARGET_TRIPLE" "$REPO_ROOT/$file" || die "$file does not target $TARGET_TRIPLE"
  # Without an explicit -march clang defaults to the Pentium 4 (SSE2).
  grep -q -- "^-march=$TARGET_MARCH\$" "$REPO_ROOT/$file" || die "$file does not set -march=$TARGET_MARCH"
done
for script in env.sh env.ps1 env.cmd; do
  grep -q "$TARGET_TRIPLE-clang" "$REPO_ROOT/env/$script" \
    || die "env/$script does not reference the $TARGET_TRIPLE wrappers"
done

version="$(tr -d ' \r\n' < "$REPO_ROOT/VERSION")"
echo "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || die "VERSION '$version' is not X.Y.Z"

if [ $# -ge 1 ] && [ -n "$1" ]; then
  tag_version="$(normalize_version "$1")"
  [ "$tag_version" = "$version" ] || die "tag $1 does not match VERSION $version"
  grep -q "^## \[$version\]" "$REPO_ROOT/CHANGELOG.md" \
    || die "CHANGELOG.md has no '## [$version]' section"
fi

log "pins are consistent (bundle $version, LLVM $LLVM_VERSION, musl $MUSL_VERSION, Linux $LINUX_VERSION)"
