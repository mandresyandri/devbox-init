#!/usr/bin/env bash
#
# devbox-port — ramène sur localhost des ports publiés par Docker.
#
#   devbox-port 3000          localhost:3000 → docker:3000
#   devbox-port 3000 5432     plusieurs ports à la fois
#
# Reste au premier plan : Ctrl-C pour arrêter.

set -euo pipefail

[[ $# -gt 0 ]] || { echo "Usage : devbox-port PORT [PORT…]" >&2; exit 1; }
for p in "$@"; do
    [[ "$p" =~ ^[0-9]{1,5}$ ]] || { echo "Port invalide : $p" >&2; exit 1; }
done

trap 'kill $(jobs -p) 2>/dev/null' EXIT
for p in "$@"; do
    socat "TCP-LISTEN:$p,bind=127.0.0.1,fork,reuseaddr" "TCP:docker:$p" &
    echo "localhost:$p → docker:$p"
done
wait
