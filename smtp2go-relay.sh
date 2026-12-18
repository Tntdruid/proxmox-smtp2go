#!/bin/bash
# Send all mail from a Proxmox host (PVE, PBS) through SMTP2GO via Postfix.
#
#   smtp2go-relay.sh                      interactive setup
#   smtp2go-relay.sh --user U --from proxmox@example.com [--port 587]
#   smtp2go-relay.sh U                    same as --user U
#   smtp2go-relay.sh --test you@example.com
#   smtp2go-relay.sh --remove             undo the relay settings
#
# The SMTP password is read from SMTP2GO_PASSWORD, or asked for. It is never
# taken as an argument, so it does not end up in the shell history.
set -euo pipefail

VERSION=1.0.0
HOST="mail.smtp2go.com"
PORT=587
USER_NAME=""
FROM=""
TEST_TO=""
ACTION="install"

SASL=/etc/postfix/sasl_passwd
CANON=/etc/postfix/smtp2go_sender_canonical
BACKUP=/etc/postfix/main.cf.smtp2go.bak
KEYS="relayhost smtp_sasl_auth_enable smtp_sasl_password_maps smtp_sasl_security_options
smtp_sasl_mechanism_filter smtp_tls_security_level smtp_tls_wrappermode sender_canonical_maps"

die() { echo "Error: $*" >&2; exit 1; }

usage() { sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while [ $# -gt 0 ]; do
    case "$1" in
        --user) USER_NAME="${2:-}"; shift 2 ;;
        --from) FROM="${2:-}"; shift 2 ;;
        --port) PORT="${2:-}"; shift 2 ;;
        --test) ACTION="test"; TEST_TO="${2:-}"; shift 2 ;;
        --remove) ACTION="remove"; shift ;;
        --version) echo "smtp2go-relay $VERSION"; exit 0 ;;
        -h|--help) usage 0 ;;
        -*) echo "Unknown argument: $1" >&2; usage 1 ;;
        *)  # a bare argument is the SMTP user, the first time
            if [ -z "$USER_NAME" ]; then USER_NAME="$1"; shift
            else echo "Unknown argument: $1" >&2; usage 1; fi ;;
    esac
done

[ "$(id -u)" -eq 0 ] || die "run this script as root."
command -v postconf >/dev/null || die "Postfix is not installed."

send_test() {
    [ -n "$1" ] || die "--test needs a recipient."
    printf 'To: %s\nSubject: SMTP2GO test from %s\n\nTest mail sent %s through SMTP2GO.\n' \
        "$1" "$(hostname -f)" "$(date -R)" | sendmail "$1"
    echo "Test mail sent to $1. Follow the delivery with: journalctl -u postfix -f"
}

if [ "$ACTION" = "test" ]; then
    send_test "$TEST_TO"
    exit 0
fi

if [ "$ACTION" = "remove" ]; then
    for k in $KEYS; do postconf -X "$k" 2>/dev/null || true; done
    rm -f "$SASL" "$SASL.db" "$CANON"
    systemctl restart postfix
    echo "The relay is removed; Postfix delivers directly again."
    exit 0
fi

# --- install ---------------------------------------------------------------
case "$PORT" in
    25|587|2525|8025|80) WRAPPER=no ;;
    465|8465|443) WRAPPER=yes ;;
    *) die "unknown SMTP2GO port $PORT (use 587, 2525, 8025, 80, 465, 8465 or 443)." ;;
esac

if [ -z "$USER_NAME" ]; then read -rp "SMTP2GO SMTP username: " USER_NAME; fi
if [ -z "$FROM" ]; then
    echo "The sender address is the e-mail address mail is sent from (not the SMTP user)."
    echo "Its domain must be verified at SMTP2GO, e.g. proxmox@example.com."
    read -rp "Sender address: " FROM
fi
PASS="${SMTP2GO_PASSWORD:-}"
if [ -z "$PASS" ]; then IFS= read -rsp "SMTP2GO SMTP password: " PASS; echo; fi

[ -n "$USER_NAME" ] || die "the username is missing."
[ -n "$PASS" ] || die "the password is missing."
case "$FROM" in
    *@*.*) ;;
    *) die "the sender must be an e-mail address such as proxmox@example.com, not '$FROM'." ;;
esac
case "$PASS" in *[[:space:]]*) die "the password cannot contain whitespace (Postfix sasl_passwd)." ;; esac

if ! dpkg -s libsasl2-modules >/dev/null 2>&1; then
    echo "Installing libsasl2-modules ..."
    apt-get install -y libsasl2-modules >/dev/null
fi

[ -f "$BACKUP" ] || cp -p /etc/postfix/main.cf "$BACKUP"

umask 077
printf '[%s]:%s %s:%s\n' "$HOST" "$PORT" "$USER_NAME" "$PASS" > "$SASL"
chmod 600 "$SASL"
postmap "hash:$SASL"
chmod 600 "$SASL.db"
umask 022

# SMTP2GO only accepts senders on verified domains, so every local sender
# (root@pve.local, backup@..., cron) is rewritten to the given address.
# Postfix's own bounce senders are left alone: a rewritten double-bounce is
# no longer recognised as one, so a failed bounce bounces again, in a loop.
cat > "$CANON" <<EOF
if !/^(MAILER-DAEMON|double-bounce)(@.*)?\$/
/.+/ $FROM
endif
EOF

postconf -e \
    "relayhost = [$HOST]:$PORT" \
    "smtp_sasl_auth_enable = yes" \
    "smtp_sasl_password_maps = hash:$SASL" \
    "smtp_sasl_security_options = noanonymous" \
    "smtp_sasl_mechanism_filter = plain, login" \
    "smtp_tls_security_level = encrypt" \
    "smtp_tls_wrappermode = $WRAPPER" \
    "sender_canonical_maps = regexp:$CANON"

postfix check
systemctl restart postfix

echo "Postfix now sends all mail through $HOST:$PORT as $FROM."
echo "The original main.cf is in $BACKUP."
echo "Test: $0 --test you@example.com"
