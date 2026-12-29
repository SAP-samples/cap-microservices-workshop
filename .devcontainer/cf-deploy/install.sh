#!/bin/sh
set -eu

# Pinned release versions and official SHA-256 digests
CF_CLI_VERSION="8.19.0"
MULTIAPPS_VERSION="3.12.0"
MBT_VERSION="1.2.76"

TARGET_USER="${_REMOTE_USER:-vscode}"
ARCH="$(dpkg --print-architecture)"

case "${ARCH}" in
    amd64)
        CF_DEB_NAME="cf8-cli-installer_${CF_CLI_VERSION}_x86-64.deb"
        CF_DEB_SHA256="a3994b230bbf3542e7e5c7cc4490fe5411f02829c987dad19bbaac37f97954db"
        MULTIAPPS_BIN_NAME="multiapps-plugin.linux64"
        MULTIAPPS_BIN_SHA256="f989129783bb50422622ce36846db0e031f79f361b8d3141701a1fb697d3ac03"
        ;;
    arm64)
        CF_DEB_NAME="cf8-cli-installer_${CF_CLI_VERSION}_arm64.deb"
        CF_DEB_SHA256="e7bbb066d8e8194e4ed165011034a2d66e78855f5e8860348fc67dad530965c3"
        MULTIAPPS_BIN_NAME="multiapps-plugin.linuxarm64"
        MULTIAPPS_BIN_SHA256="afa6d23255f41cfc0ca966c35d8504e298c29fa66ee79e6918211518ab37674f"
        ;;
    *)
        printf 'Error: unsupported architecture: %s\n' "${ARCH}" >&2
        exit 1
        ;;
esac

TMPDIR="$(mktemp -d)"
cleanup() {
    rm -rf "${TMPDIR}"
}
trap cleanup EXIT

# 1. Install Cloud Foundry CLI v8 directly from pinned official GitHub release .deb (no curl|sh)
CF_DEB_PATH="${TMPDIR}/${CF_DEB_NAME}"
curl --proto '=https' --tlsv1.2 -fsSL \
    "https://github.com/cloudfoundry/cli/releases/download/v${CF_CLI_VERSION}/${CF_DEB_NAME}" \
    -o "${CF_DEB_PATH}"
printf '%s  %s\n' "${CF_DEB_SHA256}" "${CF_DEB_PATH}" | sha256sum -c -
dpkg -i "${CF_DEB_PATH}"

# 2. Download and cryptographically verify the pinned multiapps CLI plugin before local install
MULTIAPPS_BIN_PATH="${TMPDIR}/${MULTIAPPS_BIN_NAME}"
curl --proto '=https' --tlsv1.2 -fsSL \
    "https://github.com/cloudfoundry/multiapps-cli-plugin/releases/download/v${MULTIAPPS_VERSION}/${MULTIAPPS_BIN_NAME}" \
    -o "${MULTIAPPS_BIN_PATH}"
printf '%s  %s\n' "${MULTIAPPS_BIN_SHA256}" "${MULTIAPPS_BIN_PATH}" | sha256sum -c -
chmod 0755 "${MULTIAPPS_BIN_PATH}"
chmod 0755 "${TMPDIR}"

# Install from the SHA-256-verified local binary (no unpinned remote plugin repository download)
runuser -u "${TARGET_USER}" -- cf install-plugin -f "${MULTIAPPS_BIN_PATH}"

# 3. Install pinned Cloud MTA Build Tool (mbt) without running arbitrary npm lifecycle scripts
if [ -n "${NVM_DIR:-}" ] && [ -s "${NVM_DIR}/nvm.sh" ]; then
    set +u
    # shellcheck source=/dev/null
    . "${NVM_DIR}/nvm.sh"
    set -u
fi

npm install -g --ignore-scripts "mbt@${MBT_VERSION}"
