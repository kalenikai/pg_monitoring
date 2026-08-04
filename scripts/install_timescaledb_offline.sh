#!/usr/bin/env bash
# Install TimescaleDB from a previously downloaded offline package bundle
# on an isolated host (no internet required).
#
# Usage:
#   sudo ./install_timescaledb_offline.sh [--pg 16|17|18] [--dir /path/to/offline-packages]
#
# Primary target: Ubuntu 22.04 / 24.04. Also supports Debian bookworm and EL9
# if matching packages are present in the bundle.
set -euo pipefail

PG_MAJOR="${PG_MAJOR:-16}"
BUNDLE_DIR=""

usage() {
  cat <<'EOF'
Usage: sudo install_timescaledb_offline.sh [options]

Install TimescaleDB from offline packages on an isolated Ubuntu host
(22.04 jammy or 24.04 noble).

Options:
  --pg N          PostgreSQL major version (16, 17, or 18). Default: 16
  --dir PATH      Path to offline-packages directory (or a distro subdir).
                  Default: ../offline-packages next to this script, then ./offline-packages
  -h, --help      Show this help

Examples:
  sudo ./install_timescaledb_offline.sh --pg 16
  sudo ./install_timescaledb_offline.sh --pg 17 --dir /media/usb/offline-packages
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --pg)
      PG_MAJOR="$2"
      shift 2
      ;;
    --dir)
      BUNDLE_DIR="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run as root (sudo)." >&2
  exit 1
fi

case "${PG_MAJOR}" in
  16|17|18) ;;
  *)
    echo "Unsupported --pg value: ${PG_MAJOR} (use 16, 17, or 18)" >&2
    exit 1
    ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "${BUNDLE_DIR}" ]]; then
  if [[ -d "${SCRIPT_DIR}/../offline-packages" ]]; then
    BUNDLE_DIR="${SCRIPT_DIR}/../offline-packages"
  elif [[ -d "${PWD}/offline-packages" ]]; then
    BUNDLE_DIR="${PWD}/offline-packages"
  else
    echo "Could not find offline-packages directory. Pass --dir." >&2
    exit 1
  fi
fi
BUNDLE_DIR="$(cd "${BUNDLE_DIR}" && pwd)"

detect_distro_dir() {
  if [[ -f /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release
  else
    echo "Cannot read /etc/os-release" >&2
    exit 1
  fi

  local candidate=""
  case "${ID:-}" in
    ubuntu)
      case "${VERSION_CODENAME:-}" in
        jammy) candidate="ubuntu-jammy" ;;
        noble) candidate="ubuntu-noble" ;;
        *)
          echo "Unsupported Ubuntu codename: ${VERSION_CODENAME:-unknown}" >&2
          echo "Place matching .deb files in a directory and pass --dir <that-dir>." >&2
          exit 1
          ;;
      esac
      ;;
    debian)
      case "${VERSION_CODENAME:-}" in
        bookworm) candidate="debian-bookworm" ;;
        *)
          echo "Unsupported Debian codename: ${VERSION_CODENAME:-unknown}" >&2
          exit 1
          ;;
      esac
      ;;
    rhel|rocky|almalinux|centos|ol)
      if [[ "${VERSION_ID%%.*}" == "9" ]]; then
        candidate="el9"
      else
        echo "Unsupported EL major: ${VERSION_ID}" >&2
        exit 1
      fi
      ;;
    *)
      echo "Unsupported OS ID: ${ID:-unknown}" >&2
      exit 1
      ;;
  esac

  if [[ -d "${BUNDLE_DIR}/${candidate}" ]]; then
    echo "${BUNDLE_DIR}/${candidate}"
  elif [[ -d "${BUNDLE_DIR}" ]] && compgen -G "${BUNDLE_DIR}/*timescaledb*" > /dev/null; then
    # Already pointing at a distro subdirectory
    echo "${BUNDLE_DIR}"
  else
    echo "No packages for ${candidate} under ${BUNDLE_DIR}" >&2
    exit 1
  fi
}

PKG_DIR="$(detect_distro_dir)"
echo "Using packages from: ${PKG_DIR}"
echo "Target PostgreSQL major: ${PG_MAJOR}"

if command -v dpkg >/dev/null 2>&1 && compgen -G "${PKG_DIR}/*.deb" > /dev/null; then
  mapfile -t DEBS < <(find "${PKG_DIR}" -maxdepth 1 -type f \( \
    -name "timescaledb-tools_*.deb" -o \
    -name "timescaledb-2-loader-postgresql-${PG_MAJOR}_*.deb" -o \
    -name "timescaledb-2-postgresql-${PG_MAJOR}_*.deb" \
  \) | sort)

  if [[ ${#DEBS[@]} -lt 3 ]]; then
    echo "Expected 3 .deb packages for PG${PG_MAJOR} (tools, loader, timescaledb). Found ${#DEBS[@]}:" >&2
    printf '  %s\n' "${DEBS[@]:-}" >&2
    exit 1
  fi

  echo "Installing:"
  printf '  %s\n' "${DEBS[@]}"
  dpkg -i "${DEBS[@]}" || apt-get -y -f install

elif command -v rpm >/dev/null 2>&1 && compgen -G "${PKG_DIR}/*.rpm" > /dev/null; then
  mapfile -t RPMS < <(find "${PKG_DIR}" -maxdepth 1 -type f \( \
    -name "timescaledb-tools-*.rpm" -o \
    -name "timescaledb-2-loader-postgresql-${PG_MAJOR}-*.rpm" -o \
    -name "timescaledb-2-postgresql-${PG_MAJOR}-*.rpm" \
  \) | sort)

  if [[ ${#RPMS[@]} -lt 3 ]]; then
    echo "Expected 3 .rpm packages for PG${PG_MAJOR}. Found ${#RPMS[@]}:" >&2
    printf '  %s\n' "${RPMS[@]:-}" >&2
    exit 1
  fi

  echo "Installing:"
  printf '  %s\n' "${RPMS[@]}"
  if command -v dnf >/dev/null 2>&1; then
    dnf -y localinstall "${RPMS[@]}"
  else
    yum -y localinstall "${RPMS[@]}"
  fi
else
  echo "No matching .deb/.rpm packages in ${PKG_DIR}" >&2
  exit 1
fi

if command -v timescaledb-tune >/dev/null 2>&1; then
  echo
  echo "Optional: tune PostgreSQL for TimescaleDB:"
  echo "  sudo timescaledb-tune --quiet --yes"
fi

echo
echo "Next steps on the isolated host:"
echo "  1. Ensure shared_preload_libraries includes 'timescaledb' (timescaledb-tune does this)."
echo "  2. Restart PostgreSQL: systemctl restart postgresql  # or postgresql-${PG_MAJOR}"
echo "  3. As a superuser: CREATE EXTENSION IF NOT EXISTS timescaledb;"
echo "Done."
