#!/usr/bin/with-contenv bash
# shellcheck shell=bash
#
# Service de fond : ramène sur 127.0.0.1 les ports de dev que VS Code ne voit pas seul.
#   - ports publiés par Docker, dont le moteur est dans un conteneur voisin ;
#   - serveurs qui n'écoutent que sur ::1 (Vite, par exemple).
# Chaque port a ensuite son adresse https://<port>-<domaine de la devbox>.

[[ "$(id -u)" == 0 ]] && exec s6-setuidgid abc "$0"

SOCK=/config/.devbox/docker.sock
DECALAGE=40000   # le même que dans docker-compose.yml (service docker)
declare -A pid cible

# Ports TCP en écoute sur les adresses (hexadécimales) données.
ecoute() {
    local f="$1" adresses="$2" h
    sed -nE "s/^ *[0-9]+: ($adresses):([0-9A-F]{4}) [0-9A-F]+:0000 0A .*/\2/p" "$f" \
        | while read -r h; do echo "$((16#$h))"; done
}
arreter() { kill "${pid[$1]}" 2>/dev/null; wait "${pid[$1]}" 2>/dev/null; unset "pid[$1]" "cible[$1]"; }
trap 'kill $(jobs -p) 2>/dev/null; exit 0' TERM INT

while true; do
    declare -A voulu=()

    while read -r p; do
        [[ -n "$p" ]] && voulu[$p]="TCP6:[::1]:$p"
    done < <(ecoute /proc/net/tcp6 '0{24}01000000')

    if [[ "${DEVBOX_DOCKER:-0}" == 1 && -S "$SOCK" ]]; then
        while read -r p ip; do
            case "$ip" in
                # Publié sur la boucle locale du moteur : le service docker le relaie plus haut.
                127.*) (( p + DECALAGE <= 65535 )) && voulu[$p]="TCP:docker:$((p + DECALAGE))" ;;
                *:*)   ;;
                *)     voulu[$p]="TCP:docker:$p" ;;
            esac
        done < <(curl -s --max-time 2 --unix-socket "$SOCK" http://docker/containers/json \
                 | jq -r '.[].Ports[]? | select(.Type == "tcp" and .PublicPort) | "\(.PublicPort) \(.IP)"' 2>/dev/null)
    fi

    for p in "${!pid[@]}"; do
        if [[ "${voulu[$p]:-}" != "${cible[$p]}" ]] || ! kill -0 "${pid[$p]}" 2>/dev/null; then
            arreter "$p"
        fi
    done

    # Un programme de la devbox qui utilise déjà le port garde la priorité.
    pris=" $(ecoute /proc/net/tcp '0{8}|0100007F'; ecoute /proc/net/tcp6 '0{32}') "
    pris="${pris//$'\n'/ }"
    for p in "${!voulu[@]}"; do
        [[ -n "${pid[$p]:-}" || "$pris" == *" $p "* ]] && continue
        socat "TCP4-LISTEN:$p,bind=127.0.0.1,fork,reuseaddr" "${voulu[$p]}" 2>/dev/null &
        pid[$p]=$!; cible[$p]="${voulu[$p]}"
        echo "[devbox] port $p prêt${PROXY_DOMAIN:+ : https://${PROXY_DOMAIN//\{\{port\}\}/$p}}"
    done

    sleep 2 & wait $!
done
