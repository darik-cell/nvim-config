#!/usr/bin/env bash
set -Eeuo pipefail

NVIM_VERSION="0.12.6"
KITTY_VERSION="0.49.2"
TREE_SITTER_VERSION="0.27.1"
FONT_VERSION="3.5.1"

usage() {
  printf 'Usage: %s [--check|--yes]\n' "$0"
}

assume_yes=false
check_only=false
case "${1-}" in
  "") ;;
  --check) check_only=true ;;
  --yes) assume_yes=true ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

if [[ ${EUID} -eq 0 ]]; then
  printf '%s\n' 'ERROR: run this script as the desktop user, not through sudo.' >&2
  exit 1
fi
if [[ -z ${HOME:-} || ${HOME} == / ]]; then
  printf '%s\n' 'ERROR: unsafe or empty HOME.' >&2
  exit 1
fi

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
if [[ ! -d ${repo_root}/.git || ! -f ${repo_root}/.config/nvim/init.lua || ! -f ${repo_root}/.config/kitty/kitty.conf ]]; then
  printf 'ERROR: run from a complete Git checkout of this repository: %s\n' "${repo_root}" >&2
  exit 1
fi

if [[ ! -r /etc/os-release ]]; then
  printf '%s\n' 'ERROR: cannot identify the operating system.' >&2
  exit 1
fi
# shellcheck disable=SC1091
source /etc/os-release
if [[ ${ID:-} != ubuntu || ${VERSION_ID:-} != 24.04 ]]; then
  printf 'ERROR: supported host is Ubuntu 24.04; found %s %s.\n' "${ID:-unknown}" "${VERSION_ID:-unknown}" >&2
  exit 1
fi

case "$(uname -m)" in
  x86_64)
    nvim_asset="nvim-linux-x86_64.tar.gz"
    nvim_sha="474430d53e6264f6d6dd18db42d6dc9df3a1b56ca9e88a325bbf860e1a811d87"
    kitty_asset="kitty-${KITTY_VERSION}-x86_64.txz"
    kitty_sha="d573618b911e9c461bd421b96c13c74c7f1cb2f1ac9c327818d4ff84366cf5c6"
    tree_asset="tree-sitter-linux-x64.gz"
    tree_sha="d01042f94ba3d6827ddc9788e235f75d8366431be42bdf90ade534d960c98b7d"
    ;;
  aarch64|arm64)
    nvim_asset="nvim-linux-arm64.tar.gz"
    nvim_sha="8f1f64a0bdb97247034038c3823c6cbad5bdf9ecd5751b85494b71c3ee04c815"
    kitty_asset="kitty-${KITTY_VERSION}-arm64.txz"
    kitty_sha="0c81a995614426cccf0fecaf7d104d47cd63bbccf173d14976e9f92e3d60fce6"
    tree_asset="tree-sitter-linux-arm64.gz"
    tree_sha="404be5d54a4955571c4067c21d4699660eab3a534cefb0659341b207f7139ec5"
    ;;
  *)
    printf 'ERROR: unsupported architecture: %s\n' "$(uname -m)" >&2
    exit 1
    ;;
esac

missing_packages=()
need_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    missing_packages+=("$2")
  fi
}
need_command curl curl
need_command git git
need_command pgrep procps
need_command tar tar
need_command gzip gzip
need_command xz xz-utils
need_command cc build-essential
need_command rg ripgrep
need_command python3 python3
need_command node nodejs
need_command fc-cache fontconfig
need_command fc-match fontconfig
need_command xdg-open xdg-utils
need_command desktop-file-validate desktop-file-utils
need_command update-desktop-database desktop-file-utils
need_command wl-copy wl-clipboard
need_command wl-paste wl-clipboard
need_command xclip xclip
if [[ ! -r /etc/ssl/certs/ca-certificates.crt ]]; then
  missing_packages+=(ca-certificates)
fi
if command -v node >/dev/null 2>&1; then
  node_major="$(node --version | sed -E 's/^v([0-9]+).*/\1/')"
  if [[ ! ${node_major} =~ ^[0-9]+$ || ${node_major} -lt 18 ]]; then
    missing_packages+=(nodejs)
  fi
fi

if ((${#missing_packages[@]})); then
  mapfile -t missing_packages < <(printf '%s\n' "${missing_packages[@]}" | LC_ALL=C sort -u)
  printf '%s\n' 'Missing Ubuntu packages. Nothing was removed.'
  printf 'Run this command, then start install.sh again:\n  sudo apt-get update && sudo apt-get install -y --no-install-recommends'
  printf ' %q' "${missing_packages[@]}"
  printf '\n'
  exit 20
fi

# Don't let application-specific overrides redirect bootstrap outside the plan.
unset NVIM_APPNAME NVIM VIMINIT EXINIT VIM VIMRUNTIME NVIM_LOG_FILE KITTY_CONFIG_DIRECTORY
switch=(python3 -IB "${repo_root}/scripts/install/switch.py" "${NVIM_VERSION}" "${TREE_SITTER_VERSION}")
"${switch[@]}" --check
if [[ ${check_only} == true ]]; then
  printf '%s\n' 'CHECK_OK: host and dependencies are ready. Nothing was removed.'
  exit 0
fi
if [[ ${assume_yes} != true ]]; then
  printf '%s' 'Type DELETE to continue: '
  read -r answer
  if [[ ${answer} != DELETE ]]; then
    printf '%s\n' 'Cancelled. Nothing was removed.'
    exit 0
  fi
fi

# Only disposable, private staging lives here; backups never do.
temporary_dir="$(mktemp -d /tmp/configs-bootstrap.XXXXXXXX)"
trap 'rm -rf -- "${temporary_dir}"' EXIT

download() {
  local url=$1
  local sha=$2
  local output=$3
  printf 'Downloading %s\n' "${url}"
  curl --fail --location --proto '=https' --tlsv1.2 --retry 3 --output "${output}" "${url}"
  printf '%s  %s\n' "${sha}" "${output}" | sha256sum --check --status
}

nvim_archive="${temporary_dir}/${nvim_asset}"
kitty_archive="${temporary_dir}/${kitty_asset}"
tree_archive="${temporary_dir}/${tree_asset}"
font_archive="${temporary_dir}/FiraCode-${FONT_VERSION}.tar.xz"
download "https://github.com/neovim/neovim/releases/download/v${NVIM_VERSION}/${nvim_asset}" "${nvim_sha}" "${nvim_archive}"
download "https://github.com/kovidgoyal/kitty/releases/download/v${KITTY_VERSION}/${kitty_asset}" "${kitty_sha}" "${kitty_archive}"
download "https://github.com/tree-sitter/tree-sitter/releases/download/v${TREE_SITTER_VERSION}/${tree_asset}" "${tree_sha}" "${tree_archive}"
download "https://github.com/ryanoasis/nerd-fonts/releases/download/v${FONT_VERSION}/FiraCode.tar.xz" \
  "68e3bd6164864b8b514605bc34e3a87ac401c8c48682fcce6478c70263340207" "${font_archive}"

nvim_stage="${temporary_dir}/nvim"
kitty_stage="${temporary_dir}/kitty"
tree_stage="${temporary_dir}/tree-sitter"
font_stage="${temporary_dir}/font"
mkdir -p "${nvim_stage}" "${kitty_stage}" "${tree_stage}/bin" "${font_stage}"
tar -xzf "${nvim_archive}" --strip-components=1 -C "${nvim_stage}"
tar -xJf "${kitty_archive}" -C "${kitty_stage}"
gzip -dc "${tree_archive}" > "${tree_stage}/bin/tree-sitter"
chmod 755 "${tree_stage}/bin/tree-sitter"
tar -xJf "${font_archive}" -C "${font_stage}"
(
  export HOME="${temporary_dir}"
  unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
  "${nvim_stage}/bin/nvim" --version
  "${kitty_stage}/bin/kitty" --version
  "${tree_stage}/bin/tree-sitter" --version
)

# Repeat all path/ownership/session checks under lock after the downloads.
"${switch[@]}" "${temporary_dir}"
printf '\nInstallation finished. Open a new login shell so ~/.local/bin is first in PATH.\n'
