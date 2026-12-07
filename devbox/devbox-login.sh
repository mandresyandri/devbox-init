#!/usr/bin/env bash
#
# devbox-login — se connecter une fois pour toutes, sans créer de token GitHub.
#
#   1. GitHub : `gh auth login` par le navigateur (un code à valider sur github.com)
#   2. identité git (nom + email noreply) tirée du compte GitHub, si pas déjà réglée
#   3. Hugging Face : `hf auth login` (là, il faut coller un token HF)
#
# Les connexions sont enregistrées dans le home : elles survivent aux
# redémarrages et aux mises à jour de l'image. Relançable sans risque.

set -uo pipefail

say() { printf '\033[36m==>\033[0m %s\n' "$*"; }
ok()  { printf '\033[32m  ✓\033[0m %s\n' "$*"; }

# --- GitHub ----------------------------------------------------------------
say "GitHub"
if gh auth status --hostname github.com >/dev/null 2>&1; then
    ok "déjà connecté : $(gh api user --jq .login 2>/dev/null)"
else
    echo "    Un code va s'afficher : ouvre l'adresse indiquée et colle-le."
    gh auth login --hostname github.com --git-protocol https --web || exit 1
    ok "connecté : $(gh api user --jq .login 2>/dev/null)"
fi

# --- Identité git ----------------------------------------------------------
say "Identité git"
if [[ -z "$(git config --global user.name 2>/dev/null)" ]]; then
    git config --global user.name "$(gh api user --jq '.name // .login')"
fi
if [[ -z "$(git config --global user.email 2>/dev/null)" ]]; then
    git config --global user.email "$(gh api user --jq '"\(.id)+\(.login)@users.noreply.github.com"')"
fi
ok "$(git config --global user.name) <$(git config --global user.email)>"

# --- Hugging Face ----------------------------------------------------------
say "Hugging Face"
if hf auth whoami >/dev/null 2>&1; then
    ok "déjà connecté : $(hf auth whoami 2>/dev/null | head -1)"
else
    read -r -p "    Te connecter à Hugging Face maintenant ? [o/N] " answer
    if [[ "$answer" =~ ^[oOyY] ]]; then
        echo "    Crée un token sur https://huggingface.co/settings/tokens puis colle-le."
        hf auth login
    else
        ok "ignoré (tu pourras lancer « hf auth login » plus tard)"
    fi
fi

echo
echo "Terminé."
