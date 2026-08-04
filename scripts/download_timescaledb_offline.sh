#!/usr/bin/env bash
# Download TimescaleDB packages for air-gapped / isolated-host installation.
# Run on a machine with internet access, then copy the output directory
# (or the generated tarball) to the isolated host.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${OUT_DIR:-${ROOT_DIR}/offline-packages}"
TS_VERSION="${TS_VERSION:-2.29.1}"
TOOLS_VERSION="${TOOLS_VERSION:-0.19.0}"
# Space-separated PostgreSQL major versions to fetch
PG_VERSIONS="${PG_VERSIONS:-16 17 18}"
# Distros: ubuntu-jammy ubuntu-noble debian-bookworm el9
DISTROS="${DISTROS:-ubuntu-jammy ubuntu-noble debian-bookworm el9}"
ARCH="${ARCH:-amd64}" # amd64 for deb; el uses x86_64

mkdir -p "${OUT_DIR}"
cd "${OUT_DIR}"

download() {
  local url="$1"
  local dest="$2"
  if [[ -f "${dest}" ]]; then
    echo "  skip (exists): ${dest}"
    return 0
  fi
  echo "  get: ${dest}"
  curl -fsSL --retry 3 --retry-delay 2 -o "${dest}.partial" "${url}"
  mv "${dest}.partial" "${dest}"
}

deb_url() {
  # $1 = distro path e.g. ubuntu/jammy
  # $2 = filename
  # $3 = distro_version_id
  local dist="$1" file="$2" dvid="$3"
  printf 'https://packagecloud.io/timescale/timescaledb/packages/%s/%s/download.deb?distro_version_id=%s' \
    "${dist}" "${file}" "${dvid}"
}

rpm_url() {
  local dist="$1" file="$2" dvid="$3"
  printf 'https://packagecloud.io/timescale/timescaledb/packages/%s/%s/download.rpm?distro_version_id=%s' \
    "${dist}" "${file}" "${dvid}"
}

# Codename / PGDG suffix / packagecloud distro_version_id / timescaledb version suffix fragment
# ubuntu jammy: 22.04, id 237, suffix ubuntu22.04
# ubuntu noble: 24.04, id 284, suffix ubuntu24.04
# debian bookworm: 12, id 215, suffix debian12
# el9: id 240

fetch_deb_distro() {
  local label="$1" dist_path="$2" dvid="$3" os_suffix="$4" arch="$5"
  local dir="${OUT_DIR}/${label}"
  mkdir -p "${dir}"
  echo "==> ${label} (TimescaleDB ${TS_VERSION})"

  download "$(deb_url "${dist_path}" "timescaledb-tools_${TOOLS_VERSION}~${os_suffix}_${arch}.deb" "${dvid}")" \
    "${dir}/timescaledb-tools_${TOOLS_VERSION}~${os_suffix}_${arch}.deb"

  local pg pg_min file
  for pg in ${PG_VERSIONS}; do
    # Build suffix like ubuntu22.04-1614 for PG16 (version*100 + something).
    # Packagecloud uses: ubuntu22.04-1614 (PG16), -1710 (PG17), -1804 (PG18).
    case "${pg}" in
      16) pg_min=1614 ;;
      17) pg_min=1710 ;;
      18) pg_min=1804 ;;
      *)
        echo "Unsupported PG major: ${pg}" >&2
        exit 1
        ;;
    esac

    file="timescaledb-2-loader-postgresql-${pg}_${TS_VERSION}~${os_suffix}-${pg_min}_${arch}.deb"
    download "$(deb_url "${dist_path}" "${file}" "${dvid}")" "${dir}/${file}"

    file="timescaledb-2-postgresql-${pg}_${TS_VERSION}~${os_suffix}-${pg_min}_${arch}.deb"
    download "$(deb_url "${dist_path}" "${file}" "${dvid}")" "${dir}/${file}"
  done
}

fetch_el9() {
  local dir="${OUT_DIR}/el9"
  mkdir -p "${dir}"
  echo "==> el9 / Rocky/RHEL 9 (TimescaleDB ${TS_VERSION})"

  download "$(rpm_url "el/9" "timescaledb-tools-${TOOLS_VERSION}-0.el9.x86_64.rpm" "240")" \
    "${dir}/timescaledb-tools-${TOOLS_VERSION}-0.el9.x86_64.rpm"

  local pg
  for pg in ${PG_VERSIONS}; do
    download "$(rpm_url "el/9" "timescaledb-2-loader-postgresql-${pg}-${TS_VERSION}-0.el9.x86_64.rpm" "240")" \
      "${dir}/timescaledb-2-loader-postgresql-${pg}-${TS_VERSION}-0.el9.x86_64.rpm"
    download "$(rpm_url "el/9" "timescaledb-2-postgresql-${pg}-${TS_VERSION}-0.el9.x86_64.rpm" "240")" \
      "${dir}/timescaledb-2-postgresql-${pg}-${TS_VERSION}-0.el9.x86_64.rpm"
  done
}

# GPG key for verifying / documenting provenance
mkdir -p "${OUT_DIR}/keys"
download "https://packagecloud.io/timescale/timescaledb/gpgkey" "${OUT_DIR}/keys/timescaledb-packagecloud.gpg"

for distro in ${DISTROS}; do
  case "${distro}" in
    ubuntu-jammy)
      fetch_deb_distro "ubuntu-jammy" "ubuntu/jammy" "237" "ubuntu22.04" "${ARCH}"
      ;;
    ubuntu-noble)
      fetch_deb_distro "ubuntu-noble" "ubuntu/noble" "284" "ubuntu24.04" "${ARCH}"
      ;;
    debian-bookworm)
      fetch_deb_distro "debian-bookworm" "debian/bookworm" "215" "debian12" "${ARCH}"
      ;;
    el9)
      fetch_el9
      ;;
    *)
      echo "Unknown DISTROS entry: ${distro}" >&2
      exit 1
      ;;
  esac
done

# Manifest
{
  echo "TimescaleDB offline package bundle"
  echo "Generated: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "TimescaleDB version: ${TS_VERSION}"
  echo "timescaledb-tools version: ${TOOLS_VERSION}"
  echo "PostgreSQL majors: ${PG_VERSIONS}"
  echo "Distros: ${DISTROS}"
  echo "Architecture: ${ARCH} (el9 uses x86_64)"
  echo
  echo "Files:"
  find "${OUT_DIR}" -type f ! -name MANIFEST.txt -printf '%P\t%s\n' | sort
} > "${OUT_DIR}/MANIFEST.txt"

echo
echo "Done. Packages under: ${OUT_DIR}"
echo "Manifest: ${OUT_DIR}/MANIFEST.txt"
