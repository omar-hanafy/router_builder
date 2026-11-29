#!/usr/bin/env bash
# Verify the tagged publisher's file selection, dry-run it, and test its example.
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <git-revision> <new-output.tar.gz>" >&2
  exit 2
fi

repo=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
revision=$(git -C "$repo" rev-parse --verify --end-of-options "$1^{commit}")
output=$2
if [[ -e "$output" || -L "$output" ]]; then
  echo "Archive destination already exists: $output" >&2
  exit 1
fi

scratch=$(mktemp -d)
scratch=$(cd "$scratch" && pwd -P)
trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/reference" "$scratch/standalone-generator" "$scratch/unpacked"
git init --quiet "$scratch/source"
git -C "$scratch/source" fetch --quiet --depth=1 "$repo" "$revision"
git -C "$scratch/source" switch --quiet --detach FETCH_HEAD

# Compare the official workflow's untouched Git checkout with the root runtime
# package. Pub applies ancestor ignore files when publishing nested packages.
git -C "$repo" archive "$revision" -- . ':(exclude)generator' \
  ':(exclude,glob)**/pubspec_overrides.yaml' | tar -xf - -C "$scratch/reference"

archive="$scratch/router_builder.tar.gz"
publish_dir="$scratch/source/.github/pub-runtime"
# The official publisher builds its archive from a separate, fresh checkout.
dart pub publish --directory="$publish_dir" --to-archive="$archive" --skip-validation
dart pub publish --directory="$scratch/reference" \
  --to-archive="$scratch/reference.tar.gz" --skip-validation
python3 "$repo/tool/compare_package_archives.py" "$scratch/reference.tar.gz" "$archive"

# A root .pubignore can accidentally suppress the generator's own published
# files. Check the normal nested package against its standalone Git tree.
git -C "$repo" archive "$revision:generator" | tar -xf - -C "$scratch/standalone-generator"
dart pub publish --directory="$scratch/standalone-generator" \
  --to-archive="$scratch/standalone-generator.tar.gz" --skip-validation
dart pub publish --directory="$scratch/source/generator" \
  --to-archive="$scratch/nested-generator.tar.gz" --skip-validation
python3 "$repo/tool/compare_package_archives.py" \
  "$scratch/standalone-generator.tar.gz" "$scratch/nested-generator.tar.gz"

tar -tzf "$archive" > "$scratch/contents"
if grep -E '^(generator(/|$)|(.*/)?pubspec_overrides\.yaml$)' "$scratch/contents"; then
  echo "Runtime archive contains generator sources or a local dependency override." >&2
  exit 1
fi
tar -xzf "$archive" -C "$scratch/unpacked"
for file in pubspec.yaml lib/router_builder.dart lib/fix_data.yaml example/pubspec.yaml example/lib/main.dart example/lib/routes.g.dart; do
  if [[ ! -f "$scratch/unpacked/$file" ]]; then
    echo "Runtime archive is missing $file." >&2
    exit 1
  fi
done
(
  cd "$publish_dir"
  dart pub get
  dart pub publish --dry-run
)
(
  cd "$scratch/unpacked/example"
  flutter pub get
  dart pub deps --json | python3 -c '
import json, sys
packages = json.load(sys.stdin)["packages"]
by_name = {p["name"]: p for p in packages}
for name, source in (("router_builder", "path"), ("router_builder_generator", "hosted")):
    package = by_name[name]
    if package["source"] != source:
        sys.exit(f"Archived example must resolve {name} from {source}.")
    print("Archived example resolved", name, package["version"], "from", source)
'
  mv lib/routes.g.dart "$scratch/expected-routes.g.dart"
  dart run build_runner build
  dart format lib/routes.g.dart
  diff -u "$scratch/expected-routes.g.dart" lib/routes.g.dart
  flutter analyze --no-pub
  flutter test --no-pub
)

mv -n "$archive" "$output"
if [[ -e "$archive" ]]; then
  echo "Archive destination already exists: $output" >&2
  exit 1
fi
echo "Created $output from $revision."
