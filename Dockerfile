# syntax=docker/dockerfile:1.7
#
# devbox — ta machine de dev perso, dans un conteneur.
#
# Image code-server (linuxserver) avec, déjà installés :
#   uv + Python, Node.js (LTS), GitHub CLI, Hugging Face CLI, llama.cpp, pi,
#   AWS CLI, Clever Tools, client Docker (le moteur, optionnel, est un service
#   à part du compose).
# On l'utilise dans le navigateur. Connexion GitHub / Hugging Face une seule
# fois avec `devbox-login` (gardée dans le home). Au démarrage : dotfiles
# appliqués, réglages et extensions VS Code installés (si DOTFILES_REPO).
#
# Tout est installé HORS de /config (le volume persistant de linuxserver),
# sinon le volume masquerait les outils. /config est ton « home » : projets,
# connexions, réglages, extensions.

FROM lscr.io/linuxserver/code-server:latest

ARG TARGETARCH
ARG NODE_CHANNEL=lts
ARG LLAMA_CHANNEL=latest
ARG INSTALL_LLAMA=true
ARG INSTALL_PI=true
ARG INSTALL_AWS=true
ARG INSTALL_CLEVER=true

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# ---------------------------------------------------------------------------
# Paquets système
# ---------------------------------------------------------------------------
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      build-essential ca-certificates curl git git-lfs gnupg groff-base htop jq less \
      libgomp1 nano openssh-client rsync socat tmux unzip vim wget \
      xz-utils zip zsh \
 && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# GitHub CLI — dépôt apt officiel (paquets signés)
# ---------------------------------------------------------------------------
RUN curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      -o /usr/share/keyrings/githubcli-archive-keyring.gpg \
 && chmod go+r /usr/share/keyrings/githubcli-archive-keyring.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list \
 && apt-get update && apt-get install -y --no-install-recommends gh \
 && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# Node.js — tarball officiel, SHA256 vérifié
# ---------------------------------------------------------------------------
RUN case "$TARGETARCH" in amd64) A=x64 ;; arm64) A=arm64 ;; *) echo "arch $TARGETARCH non gérée" >&2; exit 1 ;; esac \
 && case "$NODE_CHANNEL" in \
      lts)    V="$(curl -fsSL https://nodejs.org/dist/index.json | jq -r '[.[] | select(.lts != false)][0].version')" ;; \
      latest) V="$(curl -fsSL https://nodejs.org/dist/index.json | jq -r '.[0].version')" ;; \
      *)      V="v${NODE_CHANNEL#v}" ;; \
    esac \
 && T="node-$V-linux-$A.tar.gz" && cd /tmp \
 && curl -fsSLO "https://nodejs.org/dist/$V/$T" \
 && curl -fsSL "https://nodejs.org/dist/$V/SHASUMS256.txt" | grep " $T\$" | sha256sum -c - \
 && tar -xzf "$T" -C /usr/local --strip-components=1 --exclude='*.md' --exclude=LICENSE \
 && rm -f "$T" \
 && node --version && npm --version

# ---------------------------------------------------------------------------
# uv + Python + Hugging Face CLI
# ---------------------------------------------------------------------------
COPY --from=ghcr.io/astral-sh/uv:latest /uv /uvx /usr/local/bin/

ENV HF_XET_HIGH_PERFORMANCE=1

# Python et hf de l'image vivent dans /opt (hors volume). Les variables ne valent
# que pour ce build : ensuite, ce que tu installes toi-même avec uv (autres
# Pythons, `uv tool install`) va dans ton home, donc persiste et sans root.
RUN export UV_PYTHON_INSTALL_DIR=/opt/uv/python UV_PYTHON_BIN_DIR=/usr/local/bin \
           UV_TOOL_DIR=/opt/uv/tools UV_TOOL_BIN_DIR=/usr/local/bin \
 && uv python install \
 && P="$(uv python find)" \
 && ln -sf "$P" /usr/local/bin/python3 && ln -sf "$P" /usr/local/bin/python \
 && uv tool install "huggingface_hub[cli]" \
 && chmod -R a+rX /opt/uv \
 && python --version && hf version

# ---------------------------------------------------------------------------
# Client Docker + buildx + compose — image officielle. Pas de moteur ici.
# ---------------------------------------------------------------------------
COPY --from=docker:29-cli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=docker:29-cli /usr/local/libexec/docker/cli-plugins /usr/local/libexec/docker/cli-plugins
RUN docker --version && docker buildx version && docker compose version

# ---------------------------------------------------------------------------
# llama.cpp — binaires officiels, digest SHA256 de l'API GitHub vérifié
# ---------------------------------------------------------------------------
RUN --mount=type=secret,id=github_token,required=false \
    if [ "$INSTALL_LLAMA" != "true" ]; then echo "llama.cpp ignoré"; exit 0; fi \
 && case "$TARGETARCH" in amd64) A=x64 ;; arm64) A=arm64 ;; esac \
 && AUTH=() && if [ -s /run/secrets/github_token ]; then AUTH=(-H "Authorization: Bearer $(cat /run/secrets/github_token)"); fi \
 && if [ "$LLAMA_CHANNEL" = "latest" ]; then \
      J="$(curl -fsSL "${AUTH[@]}" "https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=15" \
          | jq -c --arg p "bin-ubuntu-$A\\.tar\\.gz\$" '[.[] | select([.assets[].name] | any(test($p)))][0] // empty')"; \
    else \
      J="$(curl -fsSL "${AUTH[@]}" "https://api.github.com/repos/ggml-org/llama.cpp/releases/tags/b${LLAMA_CHANNEL#b}")"; \
    fi \
 && [ -n "$J" ] \
 && V="$(jq -r .tag_name <<<"$J")" && N="llama-$V-bin-ubuntu-$A.tar.gz" \
 && URL="$(jq -r --arg n "$N" '.assets[] | select(.name == $n) | .browser_download_url' <<<"$J")" \
 && D="$(jq -r --arg n "$N" '.assets[] | select(.name == $n) | .digest // empty' <<<"$J")" \
 && cd /tmp && curl -fsSL "$URL" -o "$N" \
 && if [ -n "$D" ]; then echo "${D#sha256:}  $N" | sha256sum -c -; else echo "ATTENTION : digest absent pour $N"; fi \
 && mkdir -p /opt/llama && tar -xzf "$N" -C /opt/llama --strip-components=1 && rm -f "$N" \
 && for b in /opt/llama/llama-*; do [ -x "$b" ] && ln -sf "$b" /usr/local/bin/; done \
 && echo "$V" > /opt/llama/VERSION \
 && llama-server --version 2>&1 | tail -2

# ---------------------------------------------------------------------------
# pi-coding-agent (npm global, installé dans /usr/local)
# ---------------------------------------------------------------------------
RUN if [ "$INSTALL_PI" = "true" ]; then \
      npm install --global --ignore-scripts @earendil-works/pi-coding-agent && pi --version; \
    fi \
 && npm cache clean --force

# ---------------------------------------------------------------------------
# AWS CLI v2 — dépôt officiel, installé par uv dans /opt comme hf
# ---------------------------------------------------------------------------
RUN if [ "$INSTALL_AWS" = "true" ]; then \
      export UV_PYTHON_INSTALL_DIR=/opt/uv/python UV_TOOL_DIR=/opt/uv/tools UV_TOOL_BIN_DIR=/usr/local/bin \
      && uv tool install --no-cache "git+https://github.com/aws/aws-cli.git@v2" \
      && rm -f /usr/local/bin/aws.cmd \
      && chmod -R a+rX /opt/uv \
      && aws --version; \
    fi

# ---------------------------------------------------------------------------
# Clever Tools, le CLI de Clever Cloud (npm global, comme pi)
# ---------------------------------------------------------------------------
RUN if [ "$INSTALL_CLEVER" = "true" ]; then \
      npm install --global --ignore-scripts clever-tools && clever --version \
      && npm cache clean --force; \
    fi

# ---------------------------------------------------------------------------
# git : réglages système + GitHub branché via gh
# ---------------------------------------------------------------------------
# git passe par `gh auth git-credential` : une fois `gh auth login` fait (ou
# GH_TOKEN fourni), git clone/push vers github.com marchent sans rien demander.
RUN ln -sf /app/code-server/bin/code-server /usr/local/bin/code-server \
 && git config --system init.defaultBranch main \
 && git config --system pull.rebase true \
 && git config --system rebase.autoStash true \
 && git config --system push.autoSetupRemote true \
 && git config --system diff.colorMoved zebra \
 && git config --system core.editor "code-server --wait" \
 && git config --system credential.https://github.com.helper "" \
 && git config --system --add credential.https://github.com.helper "!/usr/bin/gh auth git-credential" \
 && git config --system credential.https://gist.github.com.helper "" \
 && git config --system --add credential.https://gist.github.com.helper "!/usr/bin/gh auth git-credential"

# Paquets npm / outils uv installés plus tard par l'utilisateur : dans le volume,
# donc persistants et sans droits root.
ENV NPM_CONFIG_PREFIX=/config/.local/npm-global \
    PATH=/config/.local/npm-global/bin:/config/.local/bin:$PATH \
    DEFAULT_WORKSPACE=/config/workspace

# Utilisateur abc : un vrai shell pour le terminal (zsh possible via DEVBOX_SHELL).
RUN usermod -s /bin/bash abc

# Script lancé à chaque démarrage : shell, état GitHub / HF, identité git,
# dotfiles, VS Code.
COPY --chmod=755 devbox/init-devbox.sh /custom-cont-init.d/10-devbox
# Commande à lancer une fois dans le terminal : connexion GitHub + Hugging Face.
COPY --chmod=755 devbox/devbox-login.sh /usr/local/bin/devbox-login
# Service de fond : ports de dev (Docker compris) accessibles sans rien lancer.
COPY --chmod=755 devbox/devbox-ports.sh /custom-services.d/devbox-ports

EXPOSE 8443

LABEL org.opencontainers.image.source="https://github.com/mandresyandri/devbox-init" \
      org.opencontainers.image.description="Machine de dev perso dans le navigateur : code-server + uv/Python, Node, gh, hf, llama.cpp, pi, aws, clever — connexion GitHub/HF une fois avec devbox-login"
