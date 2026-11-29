#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# The kl repository for the native x86_64 KidoDarwin. kl.kido.sh publishes arm64 and arm64e
# packages only, so the x86_64 image trusts its own root (nix/image/kl-root-x86_64.1.json) and
# fetches packages from a mirror, by default the host as kido's QEMU containers reach it,
# http://10.0.2.2:8088.
#
#   scripts/kl-x86_64-repo.sh build [--version N]   keys (once), root.1.json (once), the signed repo
#   scripts/kl-x86_64-repo.sh serve [--port 8088]   serve the repo on the host's loopback
#
# Keys live in $KL_X86_64_KEYS (default ~/.config/kido/kl-x86_64): "root" signs root metadata,
# "timestamp" signs each repository version. The repo goes to $KL_X86_64_REPO (default
# ~/.cache/kido-x86/kl-repo). A new root.1.json must be copied to nix/image/kl-root-x86_64.1.json
# (public keys and signatures only) and the image rebuilt, or the image will not trust the repo.

set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
keys=${KL_X86_64_KEYS:-$HOME/.config/kido/kl-x86_64}
repo=${KL_X86_64_REPO:-$HOME/.cache/kido-x86/kl-repo}
kl_repo=${KL_REPO:-kl-repo}
os_version=26.5
os_build=25F74

usage() {
  sed -n '9,18p' "$0" >&2
  exit 2
}

cmd=${1:-}
[ -n "$cmd" ] || usage
shift

case "$cmd" in
build)
  version=""
  while [ $# -gt 0 ]; do
    case "$1" in
    --version) version=$2; shift 2 ;;
    *) usage ;;
    esac
  done
  command -v "$kl_repo" >/dev/null || {
    echo "kl-x86_64-repo: kl-repo not found; build it in kido-x64 with" >&2
    echo "  cargo build --release -p kido-kl --features publisher --bin kl-repo" >&2
    echo "and set KL_REPO to target/release/kl-repo" >&2
    exit 1
  }
  mkdir -p "$keys" "$repo/v1"
  chmod 700 "$keys"
  [ -f "$keys/root" ] || ssh-keygen -q -t ed25519 -N '' -C kl-root-x86_64 -f "$keys/root"
  [ -f "$keys/timestamp" ] || ssh-keygen -q -t ed25519 -N '' -C kl-timestamp-x86_64 -f "$keys/timestamp"
  if [ ! -f "$repo/v1/root.1.json" ]; then
    "$kl_repo" root-init --kl-version v1 --expires-days 365 \
      --root-threshold 1 --root-key "$keys/root.pub" \
      --timestamp-threshold 1 --timestamp-key "$keys/timestamp.pub" \
      --sign-key "$keys/root" -o "$repo/v1/root.1.json"
  fi
  if ! cmp -s "$repo/v1/root.1.json" "$here/nix/image/kl-root-x86_64.1.json"; then
    echo "kl-x86_64-repo: note: $repo/v1/root.1.json differs from nix/image/kl-root-x86_64.1.json;" >&2
    echo "  copy it there and rebuild the image (.#oci-x86_64) so the image trusts this repo" >&2
  fi
  catalog=$(nix build --no-link --print-out-paths "$here#packages.x86_64-linux.kl-x86_64-all")
  if [ -z "$version" ]; then
    # one more than the published timestamp version, or 1
    ts="$repo/v1/26/5/0/$os_build/latest/timestamp.json"
    version=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"] + 1)' "$ts" 2>/dev/null || echo 1)
  fi
  bash "$here/scripts/kl-build-repo.sh" --catalog "$catalog" --repo "$repo" \
    --os-version "$os_version" --os-build "$os_build" --version "$version" \
    --key "$keys/timestamp" --kl-repo "$kl_repo" --arch x86_64
  "$kl_repo" root-verify "$repo/v1/root.1.json" \
    --timestamp "$repo/v1/26/5/0/$os_build/latest/timestamp.json" \
    --timestamp-sig "$repo/v1/26/5/0/$os_build/latest/timestamp.json.sig"
  ;;
serve)
  port=8088
  while [ $# -gt 0 ]; do
    case "$1" in
    --port) port=$2; shift 2 ;;
    *) usage ;;
    esac
  done
  [ -d "$repo/v1" ] || { echo "kl-x86_64-repo: no repo at $repo; run build first" >&2; exit 1; }
  echo "serving $repo on http://127.0.0.1:$port (http://10.0.2.2:$port inside kido containers)"
  exec python3 -m http.server "$port" --bind 127.0.0.1 --directory "$repo"
  ;;
*)
  usage
  ;;
esac
