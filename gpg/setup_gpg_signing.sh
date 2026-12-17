#!/usr/bin/env bash

#*******************************************************************************
# Copyright (c) 2022 Eclipse Foundation and others.
# This program and the accompanying materials are made available
# under the terms of the Eclipse Public License 2.0
# which is available at http://www.eclipse.org/legal/epl-v20.html
# SPDX-License-Identifier: EPL-2.0
#*******************************************************************************

# Setup GPG signing only (not for central portal/Maven Central)

# Bash strict-mode
set -o errexit
set -o nounset
set -o pipefail

IFS=$'\n\t'

SCRIPT_FOLDER="$(dirname "$(readlink -f "${0}")")"
#shellcheck disable=SC1091
source "${SCRIPT_FOLDER}/../pass/pass_wrapper.sh"
#shellcheck disable=SC1091
source "${SCRIPT_FOLDER}/../utils/common.sh"

PROJECT_NAME="${1:-}"
SHORT_NAME="${PROJECT_NAME##*.}"

# check that project name is not empty
if [[ -z "${PROJECT_NAME}" ]]; then
  printf "ERROR: a project name must be given.\n"
  exit 1
fi

JIRO_ROOT_FOLDER="$("${SCRIPT_FOLDER}/../utils/local_config.sh" "jiro-root-dir")"

cleanup() {
  rm -rf "secret-subkeys.asc" "public-keys.asc" "secret-keys.asc"
}
trap cleanup EXIT

PASS_BASE_PATH="bots/${PROJECT_NAME}/gpg"
SECRET_SUBKEYS_FILENAME="secret-subkeys.asc"

# get display name from PMI API
printf "\nGetting display name from PMI API...\n"
DISPLAY_NAME="$(curl -sSL "https://projects.eclipse.org/api/projects/${PROJECT_NAME}.json" | jq -r '.[].name')"
if [[ -z "${DISPLAY_NAME}" ]]; then
  printf "ERROR: display name for %s not found in PMI API.\n" "${PROJECT_NAME}"
  read -p "Press enter a display name for '${PROJECT_NAME}': " DISPLAY_NAME
  if [[ -z "${DISPLAY_NAME}" ]]; then
    printf "ERROR: display name must be given.\n"
    exit 1
  fi
else
  printf "Found display name: %s.\n" "${DISPLAY_NAME}"
fi

create_pgp_credentials() {
  printf "\nCreating PGP credentials...\n"
  if passw cbi "${PASS_BASE_PATH}/secret-subkeys.asc" &> /dev/null ; then
    printf "%s credentials for %s already exist. Skipping creation...\n" "${PASS_BASE_PATH}" "${PROJECT_NAME}"
  else
    "${SCRIPT_FOLDER}/../pass/add_creds_gpg.sh" "${PROJECT_NAME}" "${DISPLAY_NAME}"
  fi
}

create_jenkins_credentials() {
  printf "\n\nCreating Jenkins credentials...\n"

  #TODO: only add Jenkins credentials if they don't exist yet'

  # Add GPG passphrase
  printf "\nAdding GPG passphrase credentials...\n"
  gpg_passphrase_secret_id="gpg-passphrase"
  gpg_passphrase="$(passw cbi "${PASS_BASE_PATH}/passphrase")"

  "${JIRO_ROOT_FOLDER}/jenkins-create-credentials-token.sh" "default" "${PROJECT_NAME}" "${gpg_passphrase_secret_id}" "GPG Passphrase" "${gpg_passphrase}"

  "${JIRO_ROOT_FOLDER}/jenkins-create-credentials.sh" "${PROJECT_NAME}"

  mkdir -p "${PROJECT_NAME}"
  passw "cbi" "bots/${PROJECT_NAME}/gpg/secret-subkeys.asc" > "${PROJECT_NAME}/secret-subkeys.asc"

  cat << EOF

  # Add secret-subkeys.asc to Jenkins credentials

    * Click on name 'secret-subkeys.asc'
    * Update
    * Select 'Replace' checkbox
    * Browse
    * Open folder '${PWD}/${PROJECT_NAME}'
    * Select file 'secret-subkeys.asc'

EOF

  _open_url "https://ci.eclipse.org/${SHORT_NAME}/credentials"

  echo "* Push changes to pass"
  read -rsp $'\nPress any key to continue...\n' -n1
}

create_pgp_credentials

if [[ -d "${JIRO_ROOT_FOLDER}/instances/${PROJECT_NAME}" ]]; then
  create_jenkins_credentials
fi

# Get public key ID
public_key_id="$(passw cbi "${PASS_BASE_PATH}/key_id")"

# Show helpdesk response template
printf "\n\n# Post instructions in HelpDesk ticket...\n"
cat <<EOF
The signing key on the ${SHORT_NAME} JIPP has been created.

Your public key is https://keyserver.ubuntu.com/pks/lookup?op=vindex&search=0x${public_key_id}

The key has been signed with the webmaster's key.

The following credentials have been added to the ${SHORT_NAME} CI instance:
* ${SECRET_SUBKEYS_FILENAME}
* ${gpg_passphrase_secret_id}

EOF

