<p align="center"><img src="images/icon.png" width="128" alt=""></p>

# SMTP2GO relay for Proxmox

`smtp2go-relay.sh` sets up Postfix on a Proxmox VE or Proxmox Backup Server host to send all of
its mail through [SMTP2GO](https://www.smtp2go.com/): Proxmox notifications, backup reports,
cron, smartd, zfs-zed and anything else that sends mail.

Proxmox's default notification target ("sendmail") goes through Postfix, so it uses SMTP2GO
too; no SMTP target needs to be set up in the web interface.

## Requirements

- An SMTP user at SMTP2GO (Sending → SMTP Users). It has its own username and password; the
  login for the SMTP2GO website does not work and gives `535 Incorrect authentication data`.
- A sender domain that is verified at SMTP2GO and exists in public DNS with an MX or A record.
  A domain that is only used on the local network gives
  `550 … Unrouteable address … domain verify fail`.

Every local sender (`root@pve.local` and so on) is rewritten to the sender address you give,
because SMTP2GO refuses senders on domains that are not verified.

## Install

Copy the script to the host and run it as root:

```sh
wget https://raw.githubusercontent.com/Tntdruid/proxmox-smtp2go/main/smtp2go-relay.sh
bash smtp2go-relay.sh                                  # asks for user, sender and password
bash smtp2go-relay.sh --test you@example.com           # send a test mail
journalctl -u postfix -f                               # follow the delivery
```

Without questions:

```sh
SMTP2GO_PASSWORD='...' bash smtp2go-relay.sh --user myuser --from proxmox@example.com --port 587
```

The password is read from `SMTP2GO_PASSWORD` or asked for, never taken as an argument, so it
does not end up in the shell history.

Ports: 587, 2525, 8025 or 80 (STARTTLS); 465, 8465 or 443 (SSL). If 587 is blocked, use 2525.

Run the script again to change the user, password, sender or port.

## Remove

```sh
bash smtp2go-relay.sh --remove
```

This removes the relay settings and files. The original `main.cf` is kept in
`/etc/postfix/main.cf.smtp2go.bak`.

## What it changes

- `apt install libsasl2-modules`, if the package is missing.
- `/etc/postfix/sasl_passwd` (and `.db`), mode 0600: the SMTP2GO login.
- `/etc/postfix/smtp2go_sender_canonical`: rewrites the sender. Postfix's own bounce senders
  (`MAILER-DAEMON`, `double-bounce`) are left alone, so a bounce that fails is dropped instead
  of bouncing again in a loop.
- `main.cf`: `relayhost`, `smtp_sasl_*` (PLAIN/LOGIN only), `smtp_tls_security_level = encrypt`,
  `smtp_tls_wrappermode` and `sender_canonical_maps`.

## Troubleshooting

| Log line | Cause |
| --- | --- |
| `535 Incorrect authentication data` | Not an SMTP user, or the wrong password. Check with `postmap -q "[mail.smtp2go.com]:587" /etc/postfix/sasl_passwd`. |
| `550 … Unrouteable address … domain verify fail` | The sender domain is not verified at SMTP2GO, or has no MX/A record in public DNS. |

Mail that was deferred is retried with `postqueue -f`.

## License

MIT
