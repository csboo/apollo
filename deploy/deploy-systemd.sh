#!/usr/bin/env bash
set -Eeuo pipefail

# Edit apollo-deploy.env beside this script to configure this deployment.
# This script generates the systemd unit and Apollo runtime environment file.
# Review the printed settings and confirm them before the installer changes the host.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
readonly CONFIG_FILE="${SCRIPT_DIR}/apollo-deploy.env"

usage() {
    cat <<'EOF'
Install or upgrade Apollo as a systemd service.

Usage:
  sudo ./deploy/deploy-systemd.sh

Edit deploy/apollo-deploy.env to configure the binary,
install paths, service account, and Apollo runtime settings.
The installer prints those settings and asks for confirmation before making changes.

Options:
  -h, --help       Show this help.
EOF
}

die() {
    printf 'deploy-systemd: %s\n' "$*" >&2
    exit 1
}

cleanup() {
    [[ -z "${TEMP_BINARY}" ]] || rm -f -- "${TEMP_BINARY}"
    [[ -z "${TEMP_UNIT}" ]] || rm -f -- "${TEMP_UNIT}"
    [[ -z "${TEMP_ENV}" ]] || rm -f -- "${TEMP_ENV}"
}

if ! [ -d /run/systemd/system ]; then
    printf "ERROR: this system is supposedly not linux with systemd, the only setup this script supports\n" >&2
    printf "NOTE:  if this recognition is false, delete this check manually\n" >&2
    exit 1
fi

TEMP_BINARY=""
TEMP_UNIT=""
TEMP_ENV=""
trap cleanup EXIT

if (($# > 0)); then
    case "$1" in
        -h|--help)
            (($# == 1)) || die "help does not accept additional arguments"
            usage
            exit 0
            ;;
        *)
            die "unexpected argument: $1 (use --help for usage)"
            ;;
    esac
fi

[[ -f "${CONFIG_FILE}" && -r "${CONFIG_FILE}" ]] || die "deployment config not found or unreadable: ${CONFIG_FILE}"

# Read only simple KEY=value data. This intentionally does not execute the config as shell code.
declare -A CONFIG_SEEN=()
while IFS= read -r line || [[ -n "${line}" ]]; do
    [[ "${line}" =~ ^[[:space:]]*$ || "${line}" =~ ^[[:space:]]*# ]] && continue
    [[ "${line}" =~ ^[[:space:]]*([A-Z][A-Z0-9_]*)=(.*)$ ]] || die "invalid config line: ${line}"

    key="${BASH_REMATCH[1]}"
    value="${BASH_REMATCH[2]}"
    [[ -z "${CONFIG_SEEN[${key}]+x}" ]] || die "duplicate config key: ${key}"

    case "${key}" in
        DEPLOY_BINARY|BINARY_INSTALL_DIR|BINARY_INSTALL_NAME|SYSTEMD_UNIT_DIR|CONFIG_DIR|ENV_FILE_NAME|SERVICE_NAME|SERVICE_DESCRIPTION|SERVICE_USER|SERVICE_GROUP|WORKING_DIR|UI_DIR_NAME|STATE_DIR|STATE_FILE|PORT|IP|APOLLO_EVENT_TITLE|APOLLO_FILES_LINK|SERVICE_RESTART_POLICY)
            ;;
        *)
            die "unknown config key: ${key}"
            ;;
    esac

    if [[ "${value:0:1}" == '"' && "${value: -1}" == '"' ]]; then
        value="${value:1:${#value}-2}"
    elif [[ "${value:0:1}" == "'" && "${value: -1}" == "'" ]]; then
        value="${value:1:${#value}-2}"
    elif [[ "${value:0:1}" == '"' || "${value: -1}" == '"' || "${value:0:1}" == "'" || "${value: -1}" == "'" ]]; then
        die "unmatched quote for config key: ${key}"
    fi

    printf -v "${key}" '%s' "${value}"
    CONFIG_SEEN["${key}"]=1
done < "${CONFIG_FILE}"

required_keys=(DEPLOY_BINARY BINARY_INSTALL_DIR BINARY_INSTALL_NAME SYSTEMD_UNIT_DIR CONFIG_DIR ENV_FILE_NAME SERVICE_NAME SERVICE_DESCRIPTION SERVICE_USER SERVICE_GROUP WORKING_DIR UI_DIR_NAME STATE_DIR STATE_FILE PORT IP APOLLO_EVENT_TITLE SERVICE_RESTART_POLICY)
for key in "${required_keys[@]}"; do
    [[ -n "${CONFIG_SEEN[${key}]+x}" ]] || die "required config key missing: ${key}"
done

case "${DEPLOY_BINARY}" in
    /*) BINARY_SOURCE="${DEPLOY_BINARY}" ;;
    *) BINARY_SOURCE="${SCRIPT_DIR}/${DEPLOY_BINARY}" ;;
esac
if [[ "${BINARY_INSTALL_DIR}" != /* || "${SYSTEMD_UNIT_DIR}" != /* || "${CONFIG_DIR}" != /* || "${WORKING_DIR}" != /* || "${STATE_DIR}" != /* ]]; then
    die "install and state directories must be absolute (DEPLOY_BINARY may be relative)"
fi
for path in "${BINARY_INSTALL_DIR}" "${SYSTEMD_UNIT_DIR}" "${CONFIG_DIR}" "${WORKING_DIR}" "${STATE_DIR}"; do
    [[ "${path}" != *$'\n'* && "${path}" != *$'\r'* ]] || die "paths cannot contain newlines"
    case "/${path}/" in
        */../*) die "install paths cannot contain .. components: ${path}" ;;
    esac
done
[[ "${WORKING_DIR}" != / && "${STATE_DIR}" != / ]] || die "working and state directories cannot be the filesystem root"
[[ "${BINARY_INSTALL_DIR}" =~ ^/[A-Za-z0-9_./-]+$ && "${SYSTEMD_UNIT_DIR}" =~ ^/[A-Za-z0-9_./-]+$ && "${CONFIG_DIR}" =~ ^/[A-Za-z0-9_./-]+$ && "${WORKING_DIR}" =~ ^/[A-Za-z0-9_./-]+$ && "${STATE_DIR}" =~ ^/[A-Za-z0-9_./-]+$ ]] || die "install directories may contain only letters, numbers, /, ., _, and -"
[[ "${BINARY_INSTALL_NAME}" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || die "invalid BINARY_INSTALL_NAME"
[[ "${ENV_FILE_NAME}" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || die "invalid ENV_FILE_NAME"
[[ "${STATE_FILE}" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || die "invalid STATE_FILE"
[[ "${UI_DIR_NAME}" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || die "invalid UI_DIR_NAME"
[[ "${SERVICE_NAME}" =~ ^[A-Za-z0-9_.-]+\.service$ ]] || die "SERVICE_NAME must be a valid .service unit name without template markers"
[[ -n "${SERVICE_DESCRIPTION}" ]] || die "SERVICE_DESCRIPTION cannot be empty"
[[ "${SERVICE_DESCRIPTION}" != *$'\n'* && "${SERVICE_DESCRIPTION}" != *$'\r'* ]] || die "SERVICE_DESCRIPTION cannot contain line breaks"
[[ "${SERVICE_USER}" =~ ^[a-z_][a-z0-9_-]*$ && "${SERVICE_GROUP}" =~ ^[a-z_][a-z0-9_-]*$ ]] || die "service user and group names must use lowercase letters, numbers, _ or -"
[[ "${PORT}" =~ ^[0-9]{1,5}$ ]] || die "PORT must be between 1 and 65535"
PORT_NUMBER=$((10#${PORT}))
((PORT_NUMBER > 0 && PORT_NUMBER <= 65535)) || die "PORT must be between 1 and 65535"
[[ -n "${IP}" && -n "${APOLLO_EVENT_TITLE}" ]] || die "IP and APOLLO_EVENT_TITLE cannot be empty"
case "${SERVICE_RESTART_POLICY}" in
    no|on-success|on-failure|on-abnormal|on-watchdog|on-abort|always) ;;
    *) die "invalid SERVICE_RESTART_POLICY: ${SERVICE_RESTART_POLICY}" ;;
esac

BINARY_DEST="${BINARY_INSTALL_DIR}/${BINARY_INSTALL_NAME}"
UNIT_DEST="${SYSTEMD_UNIT_DIR}/${SERVICE_NAME}"
ENV_DEST="${CONFIG_DIR}/${ENV_FILE_NAME}"
APOLLO_STATE_PATH="${STATE_DIR}/${STATE_FILE}"
UI_SOURCE="${SCRIPT_DIR}/public"
UI_DEST="${WORKING_DIR}/${UI_DIR_NAME}"

[[ -f "${BINARY_SOURCE}" && -x "${BINARY_SOURCE}" ]] || die "server binary must exist and be executable: ${BINARY_SOURCE}"
[[ -d "${UI_SOURCE}" ]] || die "UI source directory not found: ${UI_SOURCE}"
[[ "$(uname -s)" == Linux ]] || die "this installer targets Linux systemd servers"
((EUID == 0)) || die "run as root (for example: sudo $0)"

for command_name in install getent groupadd useradd nologin mktemp mv rm cp chown chmod dirname; do
    command -v "${command_name}" >/dev/null 2>&1 || die "required command not found: ${command_name}"
done

if [[ -e "${ENV_DEST}" || -L "${ENV_DEST}" ]]; then
    [[ -f "${ENV_DEST}" && ! -L "${ENV_DEST}" ]] || die "existing environment path is not a regular file: ${ENV_DEST}"
fi
if [[ -e "${APOLLO_STATE_PATH}" || -L "${APOLLO_STATE_PATH}" ]]; then
    [[ -f "${APOLLO_STATE_PATH}" && ! -L "${APOLLO_STATE_PATH}" ]] || die "existing state path is not a regular file: ${APOLLO_STATE_PATH}"
fi

printf '%s\n' \
    'Apollo deployment configuration' \
    "  Config file:          ${CONFIG_FILE}" \
    "  Binary source:        ${BINARY_SOURCE}" \
    "  Binary destination:   ${BINARY_DEST}" \
    "  Unit destination:     ${UNIT_DEST}" \
    "  Service:              ${SERVICE_NAME}" \
    "  Description:          ${SERVICE_DESCRIPTION}" \
    "  Service account:      ${SERVICE_USER}:${SERVICE_GROUP}" \
    "  Working directory:    ${WORKING_DIR}" \
    "  UI dir name:          ${UI_DIR_NAME}" \
    "  Runtime env file:     ${ENV_DEST} (will be generated from this config)" \
    "  State directory:      ${STATE_DIR}" \
    "  State file:           ${STATE_FILE}" \
    "  Port:                 ${PORT}" \
    "  Bind address:         ${IP}" \
    "  Event title:          ${APOLLO_EVENT_TITLE}" \
    "  Files link:           ${APOLLO_FILES_LINK:-(not set)}" \
    "  Restart policy:       ${SERVICE_RESTART_POLICY}"
printf '\nApply this configuration? Type y to continue [y/N]: '
if ! IFS= read -r CONFIRMATION; then
    CONFIRMATION=""
fi
[[ "${CONFIRMATION}" == y || "${CONFIRMATION}" == Y ]] || die "deployment cancelled; no system changes were made"

if ! getent group "${SERVICE_GROUP}" >/dev/null; then
    groupadd --system "${SERVICE_GROUP}"
fi
if ! getent passwd "${SERVICE_USER}" >/dev/null; then
    useradd --system --gid "${SERVICE_GROUP}" --home-dir "${WORKING_DIR}" \
        --shell "$(command -v nologin)" "${SERVICE_USER}"
fi

install -d -o root -g root -m 0755 "${BINARY_INSTALL_DIR}" "${SYSTEMD_UNIT_DIR}" "${CONFIG_DIR}"
install -d -o "${SERVICE_USER}" -g "${SERVICE_GROUP}" -m 0755 "${WORKING_DIR}" "${STATE_DIR}"

install -d -o "${SERVICE_USER}" -g "${SERVICE_GROUP}" -m 0755 "${UI_DEST}"
cp -R "${UI_SOURCE}/." "${UI_DEST}/"
chown -R "${SERVICE_USER}:${SERVICE_GROUP}" "${UI_DEST}"

TEMP_BINARY="$(mktemp "${BINARY_INSTALL_DIR}/.apollo.XXXXXX")"
install -o root -g root -m 0755 "${BINARY_SOURCE}" "${TEMP_BINARY}"
mv -f -- "${TEMP_BINARY}" "${BINARY_DEST}"
TEMP_BINARY=""

TEMP_ENV="$(mktemp "${CONFIG_DIR}/.apollo-env.XXXXXX")"
escaped_title="${APOLLO_EVENT_TITLE//\\/\\\\}"
escaped_title="${escaped_title//\"/\\\"}"
escaped_ip="${IP//\\/\\\\}"
escaped_ip="${escaped_ip//\"/\\\"}"
escaped_state="${APOLLO_STATE_PATH//\\/\\\\}"
escaped_state="${escaped_state//\"/\\\"}"
cat > "${TEMP_ENV}" <<EOF
PORT=${PORT}
IP="${escaped_ip}"
APOLLO_EVENT_TITLE="${escaped_title}"
APOLLO_STATE_PATH="${escaped_state}"
DIOXUS_PUBLIC_PATH="${UI_DEST}"
EOF
# printf avoids shell-expanding `$`/backticks in URLs; heredocs don't re-scan escaped values.
if [[ -n "${APOLLO_FILES_LINK}" ]]; then
    escaped_files_link="${APOLLO_FILES_LINK//\\/\\\\}"
    escaped_files_link="${escaped_files_link//\"/\\\"}"
    printf 'APOLLO_FILES_LINK="%s"\n' "${escaped_files_link}" >> "${TEMP_ENV}"
fi
chown root:root "${TEMP_ENV}"
chmod 0600 "${TEMP_ENV}"
mv -f -- "${TEMP_ENV}" "${ENV_DEST}"
TEMP_ENV=""

if [[ -e "${APOLLO_STATE_PATH}" ]]; then
    [[ -f "${APOLLO_STATE_PATH}" ]] || die "state path exists but is not a regular file: ${APOLLO_STATE_PATH}"
    chown "${SERVICE_USER}:${SERVICE_GROUP}" "${APOLLO_STATE_PATH}"
fi

TEMP_UNIT="$(mktemp "${SYSTEMD_UNIT_DIR}/.apollo-unit.XXXXXX")"
cat > "${TEMP_UNIT}" <<EOF
[Unit]
Description=${SERVICE_DESCRIPTION}
After=network-online.target

[Service]
User=${SERVICE_USER}
Group=${SERVICE_GROUP}
WorkingDirectory=${WORKING_DIR}
ExecStart=${BINARY_DEST}
EnvironmentFile=${ENV_DEST}
Restart=${SERVICE_RESTART_POLICY}

[Install]
WantedBy=multi-user.target
EOF
chown root:root "${TEMP_UNIT}"
chmod 0644 "${TEMP_UNIT}"
mv -f -- "${TEMP_UNIT}" "${UNIT_DEST}"
TEMP_UNIT=""

printf 'Apollo files installed successfully.\n'
printf 'Runtime configuration: %s (generated from %s on each deployment).\n' "${ENV_DEST}" "${CONFIG_FILE}"
printf 'To load the unit and start Apollo, run: sudo systemctl daemon-reload && sudo systemctl start %s\n' "${SERVICE_NAME}"
printf 'Logs: journalctl -u %s -f\n' "${SERVICE_NAME}"
