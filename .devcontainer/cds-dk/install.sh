#!/bin/sh
set -eu

CDSDK_VERSION="${VERSION:-10.2.2}"

# Reject floating ranges, shell metacharacters, or option flags.
if ! printf '%s\n' "${CDSDK_VERSION}" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$'; then
    printf 'Error: CDSDK_VERSION must be an exact semver version (got: %s)\n' "${CDSDK_VERSION}" >&2
    exit 1
fi

if [ -n "${NVM_DIR:-}" ] && [ -s "${NVM_DIR}/nvm.sh" ]; then
    # nvm.sh references unset variables internally; disable nounset only while sourcing it.
    set +u
    # shellcheck source=/dev/null
    . "${NVM_DIR}/nvm.sh"
    set -u
fi

npm install -g "@sap/cds-dk@${CDSDK_VERSION}"
