#!/usr/bin/with-contenv bash
# shellcheck shell=bash
#
# Lancé (en root) à chaque démarrage du conteneur, avant code-server et sshd.
#   1. shell de l'utilisateur
#   2. GitHub (GH_TOKEN) et identité git
#   3. clés SSH : la tienne (sortante) et celles autorisées à se connecter
#   4. config du serveur SSH
#   5. dotfiles (DOTFILES_REPO)
#   6. VS Code : réglages et extensions venant des dotfiles
#
# Idempotent : redémarrer le conteneur ne casse rien de ce qui est en place.

set -uo pipefail

export HOME=/config
WS="${DEFAULT_WORKSPACE:-/config/workspace}"
STATE=/config/.devbox
DF=/config/.dotfiles

say()    { echo "[devbox] $*"; }
as_abc() { s6-setuidgid abc env HOME=/config "$@"; }

mkdir -p "$WS" "$STATE" /config/.ssh
chown abc:abc "$WS" "$STATE" /config/.ssh
chmod 700 /config/.ssh

# gh accepte GH_TOKEN ou GITHUB_TOKEN ; on harmonise.
if [[ -z "${GH_TOKEN:-}" && -n "${GITHUB_TOKEN:-}" ]]; then
    export GH_TOKEN="$GITHUB_TOKEN"
fi

# ---------------------------------------------------------------------------
# 1. Shell
# ---------------------------------------------------------------------------
case "${DEVBOX_SHELL:-bash}" in
    zsh)  usermod -s /bin/zsh  abc ;;
    *)    usermod -s /bin/bash abc ;;
esac
# Compte non verrouillé (sinon sshd refuse même avec une clé) ; pas de mot de
# passe pour autant, sauf si SUDO_PASSWORD l'a défini.
if [[ "$(getent shadow abc | cut -d: -f2)" == '!'* ]]; then
    usermod -p '*' abc
fi
say "shell : $(getent passwd abc | cut -d: -f7)"

# ---------------------------------------------------------------------------
# 2. GitHub et identité git
# ---------------------------------------------------------------------------
GH_LOGIN=""
if [[ -n "${GH_TOKEN:-}" ]]; then
    if GH_USER_JSON="$(as_abc gh api user 2>/dev/null)"; then
        GH_LOGIN="$(jq -r .login <<<"$GH_USER_JSON")"
        say "GitHub connecté : $GH_LOGIN"
    else
        say "ATTENTION : GH_TOKEN refusé par GitHub (expiré ou droits insuffisants)"
    fi
else
    say "GH_TOKEN absent : git/gh vers GitHub demanderont un login (gh auth login)"
fi

name="${GIT_USER_NAME:-}"
email="${GIT_USER_EMAIL:-}"
if [[ -n "$GH_LOGIN" ]]; then
    # Valeurs tirées du compte GitHub, seulement si rien n'est déjà réglé.
    if [[ -z "$name" && -z "$(as_abc git config --global user.name 2>/dev/null)" ]]; then
        name="$(jq -r '.name // .login' <<<"$GH_USER_JSON")"
    fi
    if [[ -z "$email" && -z "$(as_abc git config --global user.email 2>/dev/null)" ]]; then
        email="$(jq -r '"\(.id)+\(.login)@users.noreply.github.com"' <<<"$GH_USER_JSON")"
    fi
fi
[[ -n "$name"  ]] && as_abc git config --global user.name  "$name"
[[ -n "$email" ]] && as_abc git config --global user.email "$email"
say "git : $(as_abc git config --global user.name 2>/dev/null || echo '?') <$(as_abc git config --global user.email 2>/dev/null || echo '?')>"

# ---------------------------------------------------------------------------
# 3. Clés SSH
# ---------------------------------------------------------------------------
# Ta clé à toi (pour aller vers tes autres serveurs) : créée une fois, persistante.
if [[ ! -f /config/.ssh/id_ed25519 ]]; then
    as_abc ssh-keygen -q -t ed25519 -N "" -C "devbox" -f /config/.ssh/id_ed25519
    say "nouvelle clé SSH créée"
fi
say "clé SSH publique de la devbox : $(cat /config/.ssh/id_ed25519.pub)"

# Clés autorisées à se connecter : SSH_AUTHORIZED_KEYS + celles de ton compte
# GitHub. Fichier géré, réécrit à chaque démarrage ; tes ajouts manuels vont
# dans ~/.ssh/authorized_keys, qui n'est jamais touché.
{
    [[ -n "${SSH_AUTHORIZED_KEYS:-}" ]] && printf '%s\n' "$SSH_AUTHORIZED_KEYS"
    if [[ -n "$GH_LOGIN" && "${SSH_GITHUB_KEYS:-true}" == "true" ]]; then
        curl -fsSL --max-time 10 "https://github.com/$GH_LOGIN.keys" 2>/dev/null || true
    fi
} | sed '/^[[:space:]]*$/d' | sort -u > "$STATE/authorized_keys"
chown abc:abc "$STATE/authorized_keys"
chmod 600 "$STATE/authorized_keys"
say "clés autorisées en SSH : $(wc -l < "$STATE/authorized_keys" | tr -d ' ')"

# ---------------------------------------------------------------------------
# 4. Serveur SSH (port 2222)
# ---------------------------------------------------------------------------
# Clé d'hôte persistante : pas d'alerte « host key changed » à chaque mise à jour.
mkdir -p "$STATE/ssh"
[[ -f "$STATE/ssh/ssh_host_ed25519_key" ]] \
    || ssh-keygen -q -t ed25519 -N "" -f "$STATE/ssh/ssh_host_ed25519_key"
chown -R root:root "$STATE/ssh"
chmod 700 "$STATE/ssh"

# sshd ne transmet pas l'environnement du conteneur : on le lui donne
# explicitement, pour que les sessions SSH (et VS Code) aient PATH, GH_TOKEN…
setenv=""
for v in PATH GH_TOKEN HF_TOKEN HF_XET_HIGH_PERFORMANCE NPM_CONFIG_PREFIX TZ LANG LANGUAGE LC_ALL; do
    [[ -n "${!v:-}" ]] && setenv+=" \"$v=${!v}\""
done

umask 077
cat > "$STATE/sshd_config" <<EOF
# Généré par init-devbox.sh à chaque démarrage — ne pas modifier.
Port 2222
HostKey $STATE/ssh/ssh_host_ed25519_key
PidFile /run/sshd-devbox.pid
AuthorizedKeysFile $STATE/authorized_keys /config/.ssh/authorized_keys
AllowUsers abc
PermitRootLogin no
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
UsePAM no
# /config appartient à root dans l'image linuxserver : le contrôle strict
# des droits du home bloquerait la connexion.
StrictModes no
AllowTcpForwarding yes
X11Forwarding no
PrintMotd no
Subsystem sftp internal-sftp
EOF
[[ -n "$setenv" ]] && echo "SetEnv$setenv" >> "$STATE/sshd_config"
umask 022

# ---------------------------------------------------------------------------
# 5. Dotfiles (comme GitHub Codespaces)
# ---------------------------------------------------------------------------
# DOTFILES_REPO = "owner/repo" ou URL. Cloné dans ~/.dotfiles, mis à jour à
# chaque démarrage. Si le commit a changé, on lance le premier script trouvé
# parmi install.sh, install, bootstrap.sh, bootstrap, script/bootstrap,
# setup.sh, setup, script/setup ; sinon on lie les fichiers .* dans le home.
DOTFILES_CHANGED=false
if [[ -n "${DOTFILES_REPO:-}" ]]; then
    case "$DOTFILES_REPO" in
        http*://*|git@*|file://*|/*) url="$DOTFILES_REPO" ;;
        *)                           url="https://github.com/$DOTFILES_REPO.git" ;;
    esac
    if [[ -d "$DF/.git" ]]; then
        as_abc git -C "$DF" pull --ff-only --quiet || say "ATTENTION : mise à jour des dotfiles impossible, on garde la version locale"
    else
        as_abc git clone --quiet ${DOTFILES_BRANCH:+--branch "$DOTFILES_BRANCH"} "$url" "$DF" \
            || say "ATTENTION : clonage des dotfiles impossible ($url)"
    fi

    if [[ -d "$DF/.git" ]]; then
        rev="$(as_abc git -C "$DF" rev-parse HEAD)"
        if [[ "$rev" != "$(cat "$STATE/dotfiles.rev" 2>/dev/null)" ]]; then
            DOTFILES_CHANGED=true
            script=""
            for f in install.sh install bootstrap.sh bootstrap script/bootstrap setup.sh setup script/setup; do
                [[ -f "$DF/$f" ]] && { script="$f"; break; }
            done
            if [[ -n "$script" ]]; then
                chmod +x "$DF/$script"
                if (cd "$DF" && as_abc "./$script"); then
                    say "dotfiles : $script exécuté"
                    echo "$rev" > "$STATE/dotfiles.rev"
                else
                    say "ATTENTION : dotfiles/$script a échoué (il sera relancé au prochain démarrage)"
                fi
            else
                for src in "$DF"/.[!.]*; do
                    base="$(basename "$src")"
                    case "$base" in .git|.github|.gitignore|.gitmodules|.DS_Store) continue ;; esac
                    dst="/config/$base"
                    if [[ -e "$dst" && ! -L "$dst" ]]; then
                        mv "$dst" "$dst.avant-dotfiles"
                    fi
                    as_abc ln -sfn "$src" "$dst"
                done
                say "dotfiles : fichiers liés dans le home"
                echo "$rev" > "$STATE/dotfiles.rev"
            fi
            chown abc:abc "$STATE/dotfiles.rev" 2>/dev/null || true
        else
            say "dotfiles : à jour (${rev:0:7})"
        fi
    fi
else
    say "DOTFILES_REPO absent : pas de dotfiles appliqués"
fi

# ---------------------------------------------------------------------------
# 6. VS Code (code-server) : dossier vscode/ des dotfiles
# ---------------------------------------------------------------------------
#   vscode/settings.json, vscode/keybindings.json → copiés quand les dotfiles changent
#   vscode/extensions.txt (un identifiant par ligne) → extensions manquantes installées
VSC="$DF/vscode"
USERDIR=/config/data/User
if [[ -d "$VSC" ]]; then
    as_abc mkdir -p "$USERDIR"
    for f in settings.json keybindings.json; do
        if [[ -f "$VSC/$f" ]] && { $DOTFILES_CHANGED || [[ ! -f "$USERDIR/$f" ]]; }; then
            as_abc cp "$VSC/$f" "$USERDIR/$f"
            say "VS Code : $f appliqué"
        fi
    done

    if [[ -f "$VSC/extensions.txt" ]]; then
        CS=(/app/code-server/bin/code-server --extensions-dir /config/extensions --user-data-dir /config/data)
        installed="$(as_abc "${CS[@]}" --list-extensions 2>/dev/null | tr '[:upper:]' '[:lower:]')"
        while read -r ext; do
            ext="${ext%%#*}"; ext="$(echo "$ext" | tr -d '[:space:]')"
            [[ -z "$ext" ]] && continue
            if ! grep -qxF "$(echo "$ext" | tr '[:upper:]' '[:lower:]')" <<<"$installed"; then
                if as_abc "${CS[@]}" --install-extension "$ext" >/dev/null 2>&1; then
                    say "VS Code : extension $ext installée"
                else
                    say "ATTENTION : extension $ext introuvable sur Open VSX"
                fi
            fi
        done < "$VSC/extensions.txt"
    fi
fi

exit 0
