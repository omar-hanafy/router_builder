#!/usr/bin/env python3
"""Materialize or verify the complete Git tree for a runtime release PR.

Pass the full main commit and the archive produced by stage_runtime_archive.sh
for that commit. For an update, use a fresh `git worktree add --no-checkout`
from release/runtime. After preparing it, `git add -f -A` in that worktree
records removals as well as new and changed files against the existing history.
"""

import argparse
from contextlib import ExitStack
import os
from pathlib import Path, PurePosixPath
import re
import subprocess
import sys
import tarfile


SOURCE = Path(__file__).resolve().parents[1]
CONTROLS = (
    ".pubignore",
    ".github/workflows/verify-runtime-release.yaml",
    ".github/workflows/publish-runtime.yaml",
)
SOURCE_MARKER = ".github/runtime-source"


def git(directory, *args, data=None):
    return subprocess.run(
        ["git", "--no-optional-locks", "-C", directory, *args],
        input=data,
        stdout=subprocess.PIPE,
        check=True,
    ).stdout


def git_files(directory, revision, *paths):
    records = git(directory, "ls-tree", "-rz", "--full-tree", revision, "--", *paths)
    files = {}
    for record in records.split(b"\0"):
        if record:
            metadata, name = record.split(b"\t", 1)
            mode, _, blob = metadata.decode("ascii").split()
            files[os.fsdecode(name)] = (mode, blob)
    return files


def release_files(revision, archive_path):
    if not re.fullmatch(r"[0-9a-f]{40}", revision):
        raise ValueError("Supply the full 40-character source commit from main.")
    if git(SOURCE, "cat-file", "-t", revision).strip() != b"commit":
        raise ValueError(f"{revision} is not a commit.")

    files = {}
    directories = set()
    with tarfile.open(archive_path, "r:gz") as archive:
        for member in archive:
            path = PurePosixPath(member.name)
            name = str(path)
            if (
                not path.parts
                or path.is_absolute()
                or ".." in path.parts
                or "\\" in name
                or any(part.casefold() == ".git" for part in path.parts)
                or path.parts[0].casefold() in {".github", ".pubignore"}
            ):
                raise ValueError(f"Unexpected runtime archive path {name!r}.")
            if name in files or name in directories:
                raise ValueError(f"Duplicate runtime archive path {name!r}.")
            if member.isdir() and member.mode == 0o755:
                directories.add(name)
            elif member.isfile() and member.mode in (0o644, 0o755):
                with archive.extractfile(member) as stream:
                    files[name] = (member.mode, stream.read())
            else:
                raise ValueError(f"Git cannot preserve the archive type or mode at {name!r}.")

    parents = {str(parent) for name in files for parent in PurePosixPath(name).parents}
    if directories - parents or files.keys() & parents:
        raise ValueError("Git cannot represent the archive's empty or conflicting directories.")
    if "pubspec.yaml" not in files:
        raise ValueError("The runtime archive has no pubspec.yaml.")

    controls = git_files(SOURCE, revision, *CONTROLS)
    for name in CONTROLS:
        if name not in controls or controls[name][0] not in ("100644", "100755"):
            raise ValueError(f"Expected a regular source file at {revision}:{name}.")
        mode, blob = controls[name]
        files[name] = (int(mode, 8) & 0o777, git(SOURCE, "cat-file", "blob", blob))
    files[SOURCE_MARKER] = (0o644, f"{revision}\n".encode("ascii"))
    return files


def require_worktree_root(directory):
    root = os.fsdecode(git(directory, "rev-parse", "--show-toplevel").rstrip(b"\n"))
    if Path(root).resolve() != directory:
        raise ValueError(f"Expected a Git worktree root at {directory}.")


def write_tree(destination, files):
    if destination.is_symlink():
        raise ValueError(f"Destination is a symbolic link: {destination}")
    destination = destination.resolve()
    if destination == SOURCE or SOURCE in destination.parents:
        raise ValueError("Choose a release destination outside the source checkout.")
    if destination.exists():
        names = {item.name for item in destination.iterdir()}
        if names == {".git"}:
            require_worktree_root(destination)
            index = git(destination, "rev-parse", "--path-format=absolute", "--git-path", "index")
            if Path(os.fsdecode(index.rstrip(b"\n"))).exists():
                raise ValueError("Choose a fresh --no-checkout worktree with no existing index.")
        elif names:
            raise ValueError("Choose an empty directory or a fresh --no-checkout worktree.")

    # Exclusive creation preserves existing paths. Roll back only entries made
    # by this run if a filesystem operation fails partway through preparation.
    with ExitStack() as rollback:
        if not destination.exists():
            destination.mkdir()
            rollback.callback(destination.rmdir)
        directories = {parent for name in files for parent in PurePosixPath(name).parents}
        directories.discard(PurePosixPath("."))
        for directory in sorted(directories, key=lambda path: (len(path.parts), path)):
            target = destination / directory
            target.mkdir()
            rollback.callback(target.rmdir)
        for name, (mode, contents) in files.items():
            target = destination / name
            with target.open("xb") as stream:
                rollback.callback(target.unlink)
                stream.write(contents)
            target.chmod(mode)
        rollback.pop_all()


def check_tree(destination, files):
    destination = destination.resolve()
    require_worktree_root(destination)
    tracked = git_files(destination, "HEAD")
    differences = []
    for name in sorted(tracked.keys() | files.keys()):
        if name not in files:
            differences.append(f"unexpected: {name}")
        elif name not in tracked:
            differences.append(f"missing: {name}")
        else:
            mode, contents = files[name]
            blob = git(destination, "hash-object", "--stdin", data=contents).decode().strip()
            if tracked[name] != (f"100{mode:o}", blob):
                differences.append(f"different contents, type or executable bit: {name}")
    if differences:
        raise ValueError("Release commit differs from its source:\n" + "\n".join(differences))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="verify the committed destination HEAD")
    parser.add_argument("source_commit")
    parser.add_argument("runtime_archive", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    files = release_files(args.source_commit, args.runtime_archive)
    if args.check:
        check_tree(args.destination, files)
        print(f"Verified {len(files)} tracked files against {args.source_commit}.")
    else:
        write_tree(args.destination, files)
        print(f"Prepared {len(files)} files from {args.source_commit} in {args.destination}.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, tarfile.TarError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
