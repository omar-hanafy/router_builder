"""Compare the paths, contents and permissions shipped in two pub archives."""

import hashlib
import sys
import tarfile
from pathlib import PurePosixPath


def manifest(path):
    entries = {}
    with tarfile.open(path, "r:gz") as archive:
        for entry in archive:
            name = PurePosixPath(entry.name)
            if name.is_absolute() or ".." in name.parts or name in entries:
                raise ValueError(f"{path}: unexpected archive path {entry.name!r}")
            if entry.isfile():
                with archive.extractfile(entry) as source:
                    contents = hashlib.sha256(source.read()).digest()
            elif entry.isdir():
                contents = None
            else:
                raise ValueError(f"{path}: expected a regular file or directory at {name}")
            entries[name] = (contents, entry.mode & 0o777)
    return entries


def compare(expected_path, actual_path):
    expected = manifest(expected_path)
    actual = manifest(actual_path)
    differences = []
    for name in sorted(expected.keys() | actual.keys()):
        if name not in actual:
            differences.append(f"missing: {name}")
        elif name not in expected:
            differences.append(f"unexpected: {name}")
        elif expected[name] != actual[name]:
            differences.append(f"different contents, type or permissions: {name}")
    if differences:
        raise SystemExit("\n".join(differences))
    print(f"{actual_path} matches {expected_path} ({len(actual)} entries).")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(f"Usage: {sys.argv[0]} <expected.tar.gz> <actual.tar.gz>")
    compare(sys.argv[1], sys.argv[2])
