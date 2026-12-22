#!/usr/bin/env python3
"""Write MANIFEST.json and SHA256SUMS into a freshly assembled bundle.

The manifest answers, for an auditor holding only the archive: which exact
component versions are inside, where each one came from, which sha256 each
source tarball had, and a digest of the target-side files that must be the same
on all five hosts. SHA256SUMS then covers every file of the bundle so that a
damaged or tampered extraction can be detected with ``sha256sum -c SHA256SUMS``
(or ``shasum -a 256 -c`` on macOS).

Only the standard library is used so that the script runs unchanged on every CI
host and in the Docker build stage.
"""

from __future__ import annotations

import argparse
import datetime as _dt
import hashlib
import json
import os
import sys
from pathlib import Path

# Files written by this script are excluded from SHA256SUMS: SHA256SUMS can
# not contain its own digest, and MANIFEST.json is listed explicitly instead.
SUMS_NAME = "SHA256SUMS"
MANIFEST_NAME = "MANIFEST.json"


def sha256_file(path: Path) -> str:
    """Return the hex sha256 of *path*, read in 1 MiB chunks.

    Chunked reading keeps memory flat for the 100+ MB clang binaries.
    """
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def read_env_file(path: Path) -> dict[str, str]:
    """Parse toolchain/versions.env (strict ``KEY=value`` lines, # comments).

    The format is intentionally restricted so that this parser and Bash's
    ``source`` always agree on the values; anything else is reported instead of
    silently skipped, because a skipped pin would vanish from the manifest.
    """
    values: dict[str, str] = {}
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        key, sep, value = line.partition("=")
        if not sep:
            raise ValueError(f"{path}: malformed line {raw!r}")
        values[key] = value
    return values


def target_files(bundle: Path, triple: str, major: str) -> list[Path]:
    """List the files that belong to the TARGET side of the bundle.

    These come from the single sysroot build shared by every host, so they must
    be byte-identical in all five archives: the sysroot (musl + kernel
    headers), the compiler-rt files in the clang resource directory, libc++ and
    its headers. Host tools (clang, lld, ...) are deliberately excluded.
    """
    roots = [
        bundle / "sysroot" / triple,
        bundle / "lib" / "clang" / major / "lib" / triple,
        bundle / "lib" / triple,
        bundle / "include" / "c++",
        bundle / "include" / triple,
    ]
    files: list[Path] = []
    for root in roots:
        if root.is_dir():
            files.extend(p for p in root.rglob("*") if p.is_file())
    # Path objects compare without case on Windows: sorting them would list the
    # same files in another order there and change the digest. Text sorts the
    # same way on every host.
    return sorted(files, key=lambda p: p.relative_to(bundle).as_posix())


def target_digest(bundle: Path, triple: str, major: str) -> tuple[str, int]:
    """Return (digest, file count) over the target-side files.

    The digest is the sha256 of the sorted ``<sha256>  <relative path>`` lines,
    so that two bundles agree if and only if every target file agrees. Paths
    use forward slashes so the value does not depend on the host OS.
    """
    lines = [
        f"{sha256_file(p)}  {p.relative_to(bundle).as_posix()}\n"
        for p in target_files(bundle, triple, major)
    ]
    if not lines:
        raise SystemExit("no target-side files found: was the sysroot merged?")
    return hashlib.sha256("".join(lines).encode()).hexdigest(), len(lines)


def host_tools(bundle: Path) -> list[dict]:
    """Describe the regular executables of bin/ (sha256 of every one).

    Symlinks and the target-named aliases are skipped: they carry no content of
    their own on Unix, and on Windows they are byte copies already covered by
    SHA256SUMS.
    """
    tools = []
    for path in sorted((bundle / "bin").iterdir()):
        if path.is_symlink() or not path.is_file() or path.suffix == ".cfg":
            continue
        tools.append({"path": path.relative_to(bundle).as_posix(), "sha256": sha256_file(path)})
    return tools


def build_info(args: argparse.Namespace) -> dict:
    """Collect provenance hints about the build itself.

    SOURCE_DATE_EPOCH is honoured so that a rebuild of the same commit can
    produce the same manifest; otherwise the current UTC time is used.
    """
    epoch = os.environ.get("SOURCE_DATE_EPOCH")
    when = (
        _dt.datetime.fromtimestamp(int(epoch), _dt.timezone.utc)
        if epoch
        else _dt.datetime.now(_dt.timezone.utc)
    )
    info = {
        "git_commit": args.git_commit,
        "date": when.replace(microsecond=0).isoformat(),
    }
    server, repo, run = (
        os.environ.get("GITHUB_SERVER_URL"),
        os.environ.get("GITHUB_REPOSITORY"),
        os.environ.get("GITHUB_RUN_ID"),
    )
    if server and repo and run:
        info["ci_run"] = f"{server}/{repo}/actions/runs/{run}"
    return info


def write_sums(bundle: Path) -> int:
    """Write SHA256SUMS in the ``sha256sum`` text format; return file count.

    Paths are relative and use forward slashes so that the file verifies with
    ``sha256sum -c`` from the bundle root on every OS. Symlinks are skipped:
    the Windows zip cannot represent them and they have no content of their own.
    """
    lines = []
    for path in sorted(p for p in bundle.rglob("*") if p.is_file() and not p.is_symlink()):
        rel = path.relative_to(bundle).as_posix()
        if rel == SUMS_NAME:
            continue
        lines.append(f"{sha256_file(path)}  {rel}\n")
    (bundle / SUMS_NAME).write_text("".join(lines), encoding="utf-8", newline="\n")
    return len(lines)


def main() -> int:
    """Entry point: parse arguments, write MANIFEST.json then SHA256SUMS."""
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--bundle", required=True, type=Path)
    parser.add_argument("--host", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--git-commit", default="unknown")
    parser.add_argument(
        "--versions-env",
        type=Path,
        default=Path(__file__).resolve().parent.parent / "toolchain" / "versions.env",
    )
    args = parser.parse_args()

    # resolve() makes relative_to() reliable even when the caller passes a
    # path containing symlinks (e.g. /tmp -> /private/tmp on macOS).
    bundle = args.bundle.resolve()
    pins = read_env_file(args.versions_env)
    triple, major = pins["TARGET_TRIPLE"], pins["LLVM_MAJOR"]
    digest, count = target_digest(bundle, triple, major)

    # Key order is kept stable on purpose (dicts preserve insertion order):
    # humans read this file, and a stable order keeps diffs between releases
    # small and meaningful.
    manifest = {
        "name": "pentium-llvm-linux-musl-toolchain",
        # What the bundle is for, so that an auditor holding only the archive
        # knows the CPU baseline the shipped libraries were compiled for.
        "target": {"triple": triple, "cpu_baseline": "pentium (i586)",
                   "forbidden_instructions": "SSE, SSE2, CMOV"},
        "version": args.version,
        "host": args.host,
        "build": build_info(args),
        "components": {
            "llvm": {"version": pins["LLVM_VERSION"], "source": pins["LLVM_SRC_URL"],
                     "source_sha256": pins["LLVM_SRC_SHA256"],
                     "license": "Apache-2.0 WITH LLVM-exception"},
            "musl": {"version": pins["MUSL_VERSION"], "source": pins["MUSL_SRC_URL"],
                     "source_sha256": pins["MUSL_SRC_SHA256"],
                     "signing_key": pins["MUSL_SIGNING_KEY_FPR"], "license": "MIT"},
            "linux_uapi_headers": {"version": pins["LINUX_VERSION"],
                                   "source": pins["LINUX_SRC_URL"],
                                   "source_sha256": pins["LINUX_SRC_SHA256"],
                                   "license": "GPL-2.0 WITH Linux-syscall-note"},
        },
        # Must be identical in the manifests of the five host bundles of a
        # release: it proves they ship the very same musl/libc++/compiler-rt.
        "target_files": {"count": count, "digest_sha256": digest},
        "host_tools": host_tools(bundle),
    }
    (bundle / MANIFEST_NAME).write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8", newline="\n"
    )
    total = write_sums(bundle)
    print(f"wrote {MANIFEST_NAME} and {SUMS_NAME} ({total} files, target digest {digest[:12]})",
          file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
