#!/usr/bin/with-contenv bash
# shellcheck shell=bash
#
# Service s6 : serveur SSH pour VS Code desktop (Remote-SSH), port 2222.
# Connexion par clé uniquement, pour l'utilisateur abc. La config est générée
# par init-devbox.sh ; sans clé autorisée, le service reste en veille.

CONF=/config/.devbox/sshd_config

if [[ "${DEVBOX_SSH:-true}" != "true" ]]; then
    echo "[devbox] SSH désactivé (DEVBOX_SSH=${DEVBOX_SSH})"
    exec sleep infinity
fi
if [[ ! -s /config/.devbox/authorized_keys && ! -s /config/.ssh/authorized_keys ]]; then
    echo "[devbox] SSH en veille : aucune clé autorisée (SSH_AUTHORIZED_KEYS ou clés de ton compte GitHub)"
    exec sleep infinity
fi

mkdir -p /run/sshd
chmod 755 /run/sshd
exec /usr/sbin/sshd -D -e -f "$CONF"
