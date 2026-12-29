#!/usr/bin/with-contenv bash
# shellcheck shell=bash
#
# Lancé (en root) à chaque démarrage du conteneur, avant code-server.
#   1. shell de l'utilisateur
#   2. GitHub (login gh ou GH_TOKEN), Hugging Face et identité git
#   3. dotfiles (DOTFILES_REPO)
#   4. VS Code : réglages et extensions venant des dotfiles
#   5. Docker : état de l'option DEVBOX_DOCKER
#   6. Ports de dev : une adresse par port
#
# Idempotent : redémarrer le conteneur ne casse rien de ce qui est en place.

set -uo pipefail

export HOME=/config
WS="${DEFAULT_WORKSPACE:-/config/workspace}"
STATE=/config/.devbox
DF=/config/.dotfiles

say()    { echo "[devbox] $*"; }
as_abc() { s6-setuidgid abc env HOME=/config "$@"; }

mkdir -p "$WS" "$STATE"
chown abc:abc "$WS" "$STATE"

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
say "shell : $(getent passwd abc | cut -d: -f7)"

# ---------------------------------------------------------------------------
# 2. GitHub et identité git
# ---------------------------------------------------------------------------
# Connexion GitHub : soit `gh auth login` déjà fait (enregistré dans le home,
# donc persistant), soit GH_TOKEN fourni en variable. git passe par gh dans
# les deux cas.
GH_LOGIN=""
if GH_USER_JSON="$(as_abc gh api user 2>/dev/null)"; then
    GH_LOGIN="$(jq -r .login <<<"$GH_USER_JSON")"
    say "GitHub connecté : $GH_LOGIN"
elif [[ -n "${GH_TOKEN:-}" ]]; then
    say "ATTENTION : GH_TOKEN refusé par GitHub (expiré ou droits insuffisants)"
elif as_abc gh auth status >/dev/null 2>&1; then
    say "ATTENTION : GitHub injoignable, connexion non vérifiée"
else
    say "GitHub : pas connecté — lance « devbox-login » dans le terminal (une seule fois)"
fi

# Hugging Face : `hf auth login` déjà fait, ou HF_TOKEN fourni.
if [[ -n "${HF_TOKEN:-}" || -s /config/.cache/huggingface/token ]]; then
    say "Hugging Face : token présent"
else
    say "Hugging Face : pas connecté — « devbox-login » ou « hf auth login » si besoin"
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
git_name="$(as_abc git config --global user.name 2>/dev/null)"
git_email="$(as_abc git config --global user.email 2>/dev/null)"
if [[ -n "$git_name$git_email" ]]; then
    say "git : $git_name <$git_email>"
else
    say "git : identité pas encore réglée (elle le sera par « devbox-login »)"
fi

# ---------------------------------------------------------------------------
# 3. Dotfiles (comme GitHub Codespaces)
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
# 4. VS Code (code-server) : dossier vscode/ des dotfiles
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

# ---------------------------------------------------------------------------
# 5. Docker (optionnel)
# ---------------------------------------------------------------------------
# Le moteur est un conteneur à part, qui pose son socket dans $STATE. Il continue
# de tourner quand la devbox seule redémarre : on ne retire le socket que si
# l'option est coupée.
if [[ "${DEVBOX_DOCKER:-0}" == "1" ]]; then
    say "Docker : activé, prêt quelques secondes après l'ouverture de la page"
else
    rm -f "$STATE/docker.sock"
    say "Docker : désactivé (DEVBOX_DOCKER=1 dans Coolify puis redéployer pour l'activer)"
fi

# ---------------------------------------------------------------------------
# 6. Ports de dev : https://<port>-<domaine de la devbox>
# ---------------------------------------------------------------------------
# Le domaine vient de Coolify. code-server sert chaque port derrière son mot de passe.
FQDN="${SERVICE_FQDN_DEVBOX:-}"; FQDN="${FQDN%%,*}"
if [[ -n "$FQDN" && -z "${PROXY_DOMAIN:-}" ]]; then
    contenv() { printf '%s' "$2" > "/run/s6/container_environment/$1"; }
    contenv PROXY_DOMAIN "{{port}}-$FQDN"
    contenv VSCODE_PROXY_URI "https://{{port}}-$FQDN"
    # Une session par devbox : sinon, se connecter à l'une déconnecte des autres.
    contenv CODE_SERVER_COOKIE_SUFFIX "${FQDN//[^a-zA-Z0-9]/-}"
    # Vite refuse les noms d'hôte inconnus : on lui déclare le domaine.
    contenv __VITE_ADDITIONAL_SERVER_ALLOWED_HOSTS ".${FQDN#*.}"
    say "ports de dev : https://<port>-$FQDN"
fi

exit 0
