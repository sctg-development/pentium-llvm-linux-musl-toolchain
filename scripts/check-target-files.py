#!/usr/bin/env python3
"""Check that the five host archives ship the same target-side files.

Usage: check-target-files.py DIR

DIR holds the ``.tar.xz`` and ``.zip`` archives of all hosts. Each MANIFEST.json
records one digest over the host-independent files (musl, kernel headers,
runtimes). The script fails unless there are five archives with one digest.

It runs on every CI build, not only for releases: a difference typically comes
from a file name that one host file system cannot hold, and finding it on a
branch costs minutes while finding it on a release tag costs hours.
"""

import glob
import json
import sys
import tarfile
import zipfile

# One archive per supported host; see the matrix of the CI workflow.
EXPECTED_ARCHIVES = 5


def is_manifest(name: str) -> bool:
    """Tell whether ``name`` is the MANIFEST.json at the root of an archive."""
    return name.endswith("/MANIFEST.json") and name.count("/") == 1


def manifest_digest(path: str) -> str:
    """Return the target-files digest recorded in the archive at ``path``.

    Raises StopIteration if the archive has no root MANIFEST.json.
    """
    if path.endswith(".zip"):
        with zipfile.ZipFile(path) as archive:
            data = archive.read(next(filter(is_manifest, archive.namelist())))
    else:
        with tarfile.open(path) as archive:
            data = archive.extractfile(next(filter(is_manifest, archive.getnames()))).read()
    return json.loads(data)["target_files"]["digest_sha256"]


def main() -> None:
    """Print the digest of every archive and exit non-zero on any difference."""
    directory = sys.argv[1]
    paths = sorted(glob.glob(f"{directory}/*.tar.xz") + glob.glob(f"{directory}/*.zip"))
    digests = {path: manifest_digest(path) for path in paths}
    for path, digest in digests.items():
        print(digest, path)
    if len(digests) != EXPECTED_ARCHIVES or len(set(digests.values())) != 1:
        sys.exit("target files differ between hosts (or a host is missing)")


if __name__ == "__main__":
    main()
