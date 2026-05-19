#!/bin/sh

set -u

CONFIG_DIR=$HOME/.config/cert-gate-shell
CONFIG_FILE=$CONFIG_DIR/config
CA_ENDPOINT=/api/v1/ssh/certificate-authorities
CERT_ENDPOINT=/api/v1/ssh/user-certificates

KEY_LIST_FILE=
CA_LIST_FILE=
API_URL_ARG=
SET_API_URL_ARG=

cleanup() {
    [ -n "$KEY_LIST_FILE" ] && rm -f "$KEY_LIST_FILE"
    [ -n "$CA_LIST_FILE" ] && rm -f "$CA_LIST_FILE"
}
trap cleanup 0 1 2 3 15

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

usage() {
    cat <<EOF
Usage:
  ./cert-gate.sh [--api-url URL]
  ./cert-gate.sh --set-api-url URL

Options:
  --api-url URL      Use URL for this run only. Does not change saved config.
  --set-api-url URL  Save URL to $CONFIG_FILE and use it for this run.
  -h, --help         Show this help.

URL precedence:
  --api-url > --set-api-url > CERT_GATE_API_URL > $CONFIG_FILE
EOF
}

need_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "missing required command: $1"
}

api_url_validation_error() {
    url=$1

    if [ -z "$url" ]; then
        printf '%s\n' 'API URL cannot be empty'
        return 0
    fi

    case $url in
        *[![:print:]]*|*[[:space:]]*)
            printf '%s\n' 'API URL must not contain whitespace or control characters'
            return 0
            ;;
    esac

    case $url in
        http://*|https://*)
            ;;
        *)
            printf '%s\n' 'API URL must start with http:// or https://'
            return 0
            ;;
    esac

    return 1
}

validate_api_url() {
    url=$1

    error=$(api_url_validation_error "$url") || return 0
    die "$error"
}

read_config_api_url() {
    [ -f "$CONFIG_FILE" ] || return 0

    awk '
        /^[[:space:]]*#/ { next }
        {
            line = $0
            if (sub(/^[[:space:]]*CERT_GATE_API_URL[[:space:]]*=[[:space:]]*/, "", line)) {
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
                if (line ~ /^".*"$/ || line ~ /^'\''.*'\''$/) {
                    line = substr(line, 2, length(line) - 2)
                }
                value = line
            }
        }
        END {
            if (value != "") {
                print value
            }
        }
    ' "$CONFIG_FILE"
}

save_config_api_url() {
    url=$1

    validate_api_url "$url"
    mkdir -p "$CONFIG_DIR" || die "failed to create config directory: $CONFIG_DIR"
    {
        printf '%s\n' '# cert-gate-shell config'
        printf 'CERT_GATE_API_URL=%s\n' "$url"
    } > "$CONFIG_FILE" || die "failed to write config file: $CONFIG_FILE"
    printf 'Saved API URL to %s\n' "$CONFIG_FILE" >&2
}

prompt_api_url() {
    while :; do
        printf 'Enter server URL: ' >&2
        IFS= read -r api_url || die "failed to read server URL"

        if error=$(api_url_validation_error "$api_url"); then
            printf 'Error: %s\n' "$error" >&2
        else
            printf '%s\n' "$api_url"
            return
        fi
    done
}

prompt_save_api_url() {
    url=$1

    while :; do
        printf 'Save server URL to %s? [y/N]: ' "$CONFIG_FILE" >&2
        IFS= read -r answer || die "failed to read save choice"

        case $answer in
            y|Y|yes|YES|Yes)
                save_config_api_url "$url"
                return
                ;;
            ''|n|N|no|NO|No)
                return
                ;;
            *)
                printf 'Please answer y or n.\n' >&2
                ;;
        esac
    done
}

parse_args() {
    while [ "$#" -gt 0 ]; do
        case $1 in
            --api-url)
                shift
                [ "$#" -gt 0 ] || die "--api-url requires a URL"
                API_URL_ARG=$1
                ;;
            --api-url=*)
                API_URL_ARG=${1#--api-url=}
                ;;
            --set-api-url)
                shift
                [ "$#" -gt 0 ] || die "--set-api-url requires a URL"
                SET_API_URL_ARG=$1
                ;;
            --set-api-url=*)
                SET_API_URL_ARG=${1#--set-api-url=}
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                die "unknown argument: $1"
                ;;
        esac
        shift
    done
}

resolve_api_base_url() {
    if [ -n "$SET_API_URL_ARG" ]; then
        save_config_api_url "$SET_API_URL_ARG"
    fi

    if [ -n "$API_URL_ARG" ]; then
        api_url=$API_URL_ARG
    elif [ -n "$SET_API_URL_ARG" ]; then
        api_url=$SET_API_URL_ARG
    elif [ -n "${CERT_GATE_API_URL:-}" ]; then
        api_url=$CERT_GATE_API_URL
    elif [ -f "$CONFIG_FILE" ]; then
        api_url=$(read_config_api_url)
        [ -n "$api_url" ] || die "config file does not contain CERT_GATE_API_URL: $CONFIG_FILE"
    else
        api_url=$(prompt_api_url)
        prompt_save_api_url "$api_url"
    fi

    validate_api_url "$api_url"
    printf '%s' "$api_url" | sed 's:/*$::'
}

make_temp_file() {
    mktemp "${TMPDIR:-/tmp}/cert-gate.XXXXXX" 2>/dev/null || mktemp -t cert-gate
}

expand_path() {
    case $1 in
        '~')
            printf '%s\n' "$HOME"
            ;;
        '~/'*)
            printf '%s%s\n' "$HOME" "${1#\~}"
            ;;
        *)
            printf '%s\n' "$1"
            ;;
    esac
}

is_ssh_public_key_file() {
    [ -f "$1" ] || return 1

    awk '
        NR == 1 {
            if ($1 ~ /^(ssh-rsa|ssh-dss|ssh-ed25519|ecdsa-sha2-nistp[0-9]+|sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com)$/ && $2 != "") {
                ok = 1
            }
        }
        END { exit ok ? 0 : 1 }
    ' "$1"
}

line_count() {
    wc -l < "$1" | tr -d '[:space:]'
}

prompt_for_selection() {
    list_file=$1
    prompt=$2
    count=$(line_count "$list_file")

    [ "$count" -gt 0 ] 2>/dev/null || die "no options found"

    number_width=${#count}
    awk -v width="$number_width" '{ printf "%*d) %s\n", width, NR, $0 }' "$list_file" >&2

    while :; do
        printf '%s [1-%s]: ' "$prompt" "$count" >&2
        IFS= read -r choice || die "failed to read selection"

        case $choice in
            ''|*[!0-9]*)
                printf 'Please enter a number between 1 and %s.\n' "$count" >&2
                continue
                ;;
        esac

        if [ "$choice" -ge 1 ] 2>/dev/null && [ "$choice" -le "$count" ] 2>/dev/null; then
            sed -n "${choice}p" "$list_file"
            return
        fi

        printf 'Please enter a number between 1 and %s.\n' "$count" >&2
    done
}

select_one_from_file() {
    list_file=$1
    prompt=$2
    count=$(line_count "$list_file")

    [ "$count" -gt 0 ] 2>/dev/null || die "no options found"

    if [ "$count" -eq 1 ]; then
        sed -n '1p' "$list_file"
        return
    fi

    prompt_for_selection "$list_file" "$prompt"
}

select_public_key() {
    printf 'Enter path to SSH public key file or directory: ' >&2
    IFS= read -r input_path || die "failed to read path"
    [ -n "$input_path" ] || die "path cannot be empty"

    input_path=$(expand_path "$input_path")

    if [ -f "$input_path" ]; then
        is_ssh_public_key_file "$input_path" || die "not an SSH public key: $input_path"
        printf '%s\n' "$input_path"
        return
    fi

    [ -d "$input_path" ] || die "path is not a file or directory: $input_path"

    KEY_LIST_FILE=$(make_temp_file)
    find "$input_path" -type f -name '*.pub' | while IFS= read -r candidate; do
        if is_ssh_public_key_file "$candidate"; then
            printf '%s\n' "$candidate"
        fi
    done | sort > "$KEY_LIST_FILE"

    count=$(line_count "$KEY_LIST_FILE")
    [ "$count" -gt 0 ] 2>/dev/null || die "no SSH public keys found in: $input_path"

    printf 'Found SSH public keys:\n' >&2
    prompt_for_selection "$KEY_LIST_FILE" 'Select public key'
}

json_escape() {
    printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'
}

json_string_field() {
    field=$1
    sed -n 's/.*"'$field'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' |
        sed 's/\\"/"/g; s/\\\\/\\/g'
}

json_string_array_field() {
    field=$1
    tr -d '\n\r' |
        sed -n 's/.*"'$field'"[[:space:]]*:[[:space:]]*\[\([^]]*\)\].*/\1/p' |
        tr ',' '\n' |
        sed 's/^[[:space:]]*"//; s/"[[:space:]]*$//; s/\\"/"/g; s/\\\\/\\/g; /^[[:space:]]*$/d'
}

certificate_path_for_key() {
    case $1 in
        *.pub)
            printf '%s-cert.pub\n' "${1%.pub}"
            ;;
        *)
            printf '%s-cert.pub\n' "$1"
            ;;
    esac
}

confirm_overwrite() {
    path=$1

    [ -e "$path" ] || return 0

    while :; do
        printf 'Certificate already exists at %s. Override? [y/N]: ' "$path" >&2
        IFS= read -r answer || die "failed to read override choice"

        case $answer in
            y|Y|yes|YES|Yes)
                return 0
                ;;
            ''|n|N|no|NO|No)
                return 1
                ;;
            *)
                printf 'Please answer y or n.\n' >&2
                ;;
        esac
    done
}

fetch_certificate_authorities() {
    url=$1
    response=$(curl -fsS "$url$CA_ENDPOINT") || die "failed to fetch certificate authorities from $url$CA_ENDPOINT"

    CA_LIST_FILE=$(make_temp_file)
    if command -v jq >/dev/null 2>&1; then
        printf '%s' "$response" | jq -r '.ca_names[]' > "$CA_LIST_FILE" ||
            die "failed to parse certificate authorities response"
    else
        printf '%s' "$response" | json_string_array_field ca_names > "$CA_LIST_FILE"
    fi

    count=$(line_count "$CA_LIST_FILE")
    [ "$count" -gt 0 ] 2>/dev/null || die "certificate authorities response did not contain ca_names"
}

issue_certificate() {
    url=$1
    ca_name=$2
    public_key=$3

    ca_json=$(json_escape "$ca_name")
    public_key_json=$(json_escape "$public_key")
    payload=$(printf '{"ca":"%s","public_key":"%s"}' "$ca_json" "$public_key_json")

    response=$(
        curl -fsS -X POST "$url$CERT_ENDPOINT" \
            -H 'Content-Type: application/json' \
            -d "$payload"
    ) || die "failed to issue certificate from $url$CERT_ENDPOINT"

    if command -v jq >/dev/null 2>&1; then
        printf '%s' "$response" | jq -r '.certificate // empty'
    else
        printf '%s' "$response" | tr -d '\n\r' | json_string_field certificate
    fi
}

parse_args "$@"

need_cmd curl
need_cmd find
need_cmd awk
need_cmd sed
need_cmd sort
need_cmd tr
need_cmd wc
need_cmd mkdir

API_BASE_URL=$(resolve_api_base_url) || exit 1

PUBLIC_KEY_PATH=$(select_public_key) || exit 1
PUBLIC_KEY=$(sed -n '1p' "$PUBLIC_KEY_PATH") || die "failed to read public key: $PUBLIC_KEY_PATH"

fetch_certificate_authorities "$API_BASE_URL"
CA_NAME=$(select_one_from_file "$CA_LIST_FILE" 'Select certificate authority') || exit 1

CERTIFICATE=$(issue_certificate "$API_BASE_URL" "$CA_NAME" "$PUBLIC_KEY") || exit 1
[ -n "$CERTIFICATE" ] || die "certificate response did not contain certificate"

CERTIFICATE_PATH=$(certificate_path_for_key "$PUBLIC_KEY_PATH")
if ! confirm_overwrite "$CERTIFICATE_PATH"; then
    printf 'Certificate was not overwritten: %s\n' "$CERTIFICATE_PATH"
    exit 0
fi

printf '%s\n' "$CERTIFICATE" > "$CERTIFICATE_PATH" || die "failed to write certificate to $CERTIFICATE_PATH"

printf 'Saved certificate to %s\n' "$CERTIFICATE_PATH"
