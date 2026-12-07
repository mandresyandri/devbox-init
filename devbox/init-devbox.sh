#!/usr/bin/with-contenv bash
# shellcheck shell=bash
#
# Lancé (en root) à chaque démarrage du conteneur, avant code-server.
#   1. identité git (variables, sinon déduite du compte GitHub)
#   2. vérification du GH_TOKEN
#   3. clonage des repos listés dans REPOS, s'ils ne sont pas déjà là
#
# Idempotent : relancer le conteneur ne change rien si tout est déjà en place.

set -uo pipefail

WS="${DEFAULT_WORKSPACE:-/config/workspace}"
export HOME=/config

say()  { echo "[devbox] $*"; }
as_abc() { s6-setuidgid abc env HOME=/config "$@"; }

mkdir -p "$WS"
chown abc:abc "$WS"

# gh accepte GH_TOKEN ou GITHUB_TOKEN ; on harmonise.
if [[ -z "${GH_TOKEN:-}" && -n "${GITHUB_TOKEN:-}" ]]; then
    export GH_TOKEN="$GITHUB_TOKEN"
fi

# ---------------------------------------------------------------------------
# 1+2. GitHub et identité git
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
    # Valeurs par défaut tirées du compte GitHub, seulement si rien n'est réglé.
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
# 3. Clonage des repos (REPOS="owner/repo autre/repo", virgules acceptées)
# ---------------------------------------------------------------------------
for spec in ${REPOS//,/ }; do
    case "$spec" in
        http*://*|git@*) url="$spec" ;;
        */*)             url="https://github.com/$spec.git" ;;
        *)               url="https://github.com/${GH_LOGIN:-?}/$spec.git" ;;
    esac
    dir="$WS/$(basename "${spec%.git}")"
    if [[ -d "$dir/.git" ]]; then
        say "déjà cloné : $dir"
    elif as_abc git clone --quiet "$url" "$dir"; then
        say "cloné : $url -> $dir"
    else
        say "ATTENTION : échec du clonage de $url"
    fi
done

exit 0
