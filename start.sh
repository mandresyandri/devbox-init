#!/usr/bin/env bash
#
# start.sh — provisionnement de l'environnement de dev (userland, sans sudo)
#
# Cible   : Ubuntu 24.04 en conteneur code-server (user "abc", HOME=/config)
# Installe: uv (+ Python), Node.js LTS (+ npm), GitHub CLI, Hugging Face CLI,
#           llama.cpp, pi-coding-agent, config git
#
# Tout vit sous ~/.local — aucun droit root n'est nécessaire et le système n'est
# jamais modifié. Le script est idempotent et relançable à l'identique.
#
#   ./start.sh                 # installe / met à jour tout
#   ./start.sh node gh         # ne traite que ces composants
#   ./start.sh --force uv      # réinstalle uv même s'il est déjà là
#   ./start.sh --help          # aide complète
#
set -euo pipefail

VERSION="2.0.0"

# ---------------------------------------------------------------------------
# Réglages (surchargeables par variable d'environnement)
# ---------------------------------------------------------------------------

PREFIX="${PREFIX:-$HOME/.local}"
BIN_DIR="$PREFIX/bin"
OPT_DIR="$PREFIX/opt"
LOG_DIR="$PREFIX/state/start-sh"

# Répertoire des paquets npm globaux. Volontairement HORS du dossier de Node :
# il survit ainsi aux montées de version de Node.
NPM_PREFIX="${NPM_PREFIX:-$PREFIX/npm-global}"

# Canal Node : "lts" (défaut), "latest", ou une version exacte ("22.11.0").
NODE_CHANNEL="${NODE_CHANNEL:-lts}"

# Version de gh : "latest" (défaut) ou une version exacte ("2.97.0").
GH_CHANNEL="${GH_CHANNEL:-latest}"

# Version de llama.cpp : "latest" (défaut) ou un tag exact ("b10612").
# Note : le tag marqué "latest" par l'API GitHub (ex: v0.2.0) n'embarque pas
# toujours de binaires — "latest" cherche donc la release la plus récente qui
# expose un tarball ubuntu-$ARCH, pas forcément celle que l'API nomme ainsi.
LLAMA_CHANNEL="${LLAMA_CHANNEL:-latest}"

# Identité git — laisser vide pour ne pas toucher au réglage existant.
GIT_USER_NAME="${GIT_USER_NAME:-}"
GIT_USER_EMAIL="${GIT_USER_EMAIL:-mandresy.andriantsoanavalona@gmail.com}"

ALL_COMPONENTS=(uv python node gh hf llama pi git)

# ---------------------------------------------------------------------------
# Affichage
# ---------------------------------------------------------------------------

if [[ -t 1 || -n "${_START_SH_COLOR:-}" ]]; then
    C_OK=$'\033[32m'; C_INFO=$'\033[36m'; C_WARN=$'\033[33m'
    C_ERR=$'\033[31m'; C_DIM=$'\033[2m'; C_OFF=$'\033[0m'
else
    C_OK= C_INFO= C_WARN= C_ERR= C_DIM= C_OFF=
fi

log()  { printf '%s==>%s %s\n' "$C_INFO" "$C_OFF" "$*"; }
ok()   { printf '%s  ✓%s %s\n' "$C_OK"   "$C_OFF" "$*"; }
skip() { printf '%s  ·%s %s%s%s\n' "$C_DIM" "$C_OFF" "$C_DIM" "$*" "$C_OFF"; }
warn() { printf '%s  !%s %s\n' "$C_WARN" "$C_OFF" "$*"; WARNINGS+=("$*"); }
die()  { printf '%s  ✗%s %s\n' "$C_ERR"  "$C_OFF" "$*" >&2; exit 1; }

WARNINGS=()

usage() {
    cat <<EOF
start.sh $VERSION — provisionne l'environnement de dev sans sudo

USAGE
    ./start.sh [OPTIONS] [COMPOSANT...]

COMPOSANTS
    uv       gestionnaire de paquets Python (Astral)
    python   interpréteur Python géré par uv
    node     Node.js + npm (tarball officiel, checksum vérifié)
    gh       GitHub CLI (release officielle, checksum vérifié)
    hf       Hugging Face CLI, isolé dans son propre venv
    llama    llama.cpp (llama-server, llama-cli, ...) — binaires officiels
    pi       pi-coding-agent (CLI d'agent de codage IA, via npm)
    git      identité et réglages git

    Sans argument, tous les composants sont traités.

OPTIONS
    -f, --force     réinstalle même si le composant est déjà présent
    -l, --list      affiche l'état de chaque composant, n'installe rien
    -q, --quiet     n'affiche que les avertissements et les erreurs
    -h, --help      cette aide
    -V, --version   version du script

VARIABLES D'ENVIRONNEMENT
    PREFIX          racine d'installation           (défaut: \$HOME/.local)
    NPM_PREFIX      paquets npm globaux             (défaut: \$PREFIX/npm-global)
    NODE_CHANNEL    lts | latest | X.Y.Z            (défaut: lts)
    GH_CHANNEL      latest | X.Y.Z                  (défaut: latest)
    LLAMA_CHANNEL   latest | bNNNNN                 (défaut: latest)
    GIT_USER_NAME   nom pour git                    (défaut: inchangé)
    GIT_USER_EMAIL  email pour git

EXEMPLES
    ./start.sh                          # tout installer
    ./start.sh --list                   # état des lieux
    NODE_CHANNEL=latest ./start.sh node # Node dernière version
    ./start.sh --force hf               # reconstruire le venv du CLI HF
    ./start.sh llama pi                 # llama.cpp + pi-coding-agent
EOF
}

# ---------------------------------------------------------------------------
# Utilitaires
# ---------------------------------------------------------------------------

have()  { command -v "$1" >/dev/null 2>&1; }
fetch() { curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 "$1"; }

# Répertoire temporaire unique, purgé quoi qu'il arrive.
TMPDIR_RUN=""

# Le trap EXIT doit restituer le code de sortie d'origine : sans le `exit $rc`
# final, c'est le statut de la dernière commande du trap qui devient celui du
# script (un `[[ ]] && rm` sans rien à supprimer renverrait 1 sur un succès).
cleanup() {
    local rc=$?
    [[ -n "$TMPDIR_RUN" && -d "$TMPDIR_RUN" ]] && rm -rf "$TMPDIR_RUN"
    exit $rc
}
trap cleanup EXIT INT TERM

tmpdir() {
    [[ -n "$TMPDIR_RUN" ]] || TMPDIR_RUN="$(mktemp -d)"
    printf '%s\n' "$TMPDIR_RUN"
}

# verify_checksum <fichier> <url_du_manifeste> <nom_dans_le_manifeste>
# Les manifestes de Node et de gh ont le même format "<sha256>  <nom>".
verify_checksum() {
    local file="$1" manifest_url="$2" name="$3" dir sums
    dir="$(dirname "$file")"
    sums="$dir/CHECKSUMS.txt"

    if ! fetch "$manifest_url" > "$sums" 2>/dev/null; then
        warn "manifeste de checksums indisponible ($manifest_url) — intégrité non vérifiée"
        return 0
    fi
    grep -E "[[:space:]]\*?${name}\$" "$sums" > "$dir/expected.txt" \
        || die "aucun checksum pour $name dans le manifeste"
    ( cd "$dir" && sha256sum -c expected.txt >/dev/null 2>&1 ) \
        || die "CHECKSUM INVALIDE pour $name — téléchargement corrompu ou altéré, abandon"
}

wanted() {
    local c
    for c in "${COMPONENTS[@]}"; do [[ "$c" == "$1" ]] && return 0; done
    return 1
}

# ---------------------------------------------------------------------------
# Analyse des arguments
# ---------------------------------------------------------------------------

FORCE=0; LIST_ONLY=0; QUIET=0
COMPONENTS=()

# Mémorisés avant le `shift` de la boucle, pour pouvoir se relancer à l'identique
# lors de la mise en place de la journalisation.
ORIG_ARGS=("$@")

while [[ $# -gt 0 ]]; do
    case "$1" in
        -f|--force)   FORCE=1 ;;
        -l|--list)    LIST_ONLY=1 ;;
        -q|--quiet)   QUIET=1 ;;
        -h|--help)    usage; exit 0 ;;
        -V|--version) printf 'start.sh %s\n' "$VERSION"; exit 0 ;;
        -*)           die "option inconnue : $1 (voir --help)" ;;
        *)
            # Pas de `continue 2` ici : depuis le `for`, le niveau 2 est le `while`,
            # ce qui sauterait le `shift` final et boucherait indéfiniment.
            matched=0
            for c in "${ALL_COMPONENTS[@]}"; do
                [[ "$c" == "$1" ]] && { COMPONENTS+=("$1"); matched=1; break; }
            done
            [[ $matched -eq 1 ]] || die "composant inconnu : $1 (voir --help)"
            ;;
    esac
    shift
done

[[ ${#COMPONENTS[@]} -eq 0 ]] && COMPONENTS=("${ALL_COMPONENTS[@]}")
[[ $QUIET -eq 1 ]] && { log() { :; }; ok() { :; }; skip() { :; }; }

# Node est inutile sans uv ? non — mais Python et hf dépendent de uv.
if { wanted python || wanted hf; } && ! wanted uv && ! have uv; then
    die "les composants 'python' et 'hf' nécessitent uv — ajoute 'uv' ou lance sans argument"
fi

# pi-coding-agent s'installe via npm : il dépend de node.
if wanted pi && ! wanted node && ! have node; then
    die "le composant 'pi' nécessite node — ajoute 'node' ou lance sans argument"
fi

# ---------------------------------------------------------------------------
# Journalisation
# ---------------------------------------------------------------------------

mkdir -p "$LOG_DIR" "$BIN_DIR" "$OPT_DIR"

# On se relance une seule fois à travers `tee` pour journaliser. C'est préférable
# à `exec > >(tee ...)` : cette forme-là fait fuir la sortie quand le script se
# termine avant que tee ait vidé son tampon, et bloque indéfiniment si un
# consommateur ferme le tube en avance (`./start.sh | head`).
if [[ $LIST_ONLY -eq 0 && -z "${_START_SH_TEE:-}" ]]; then
    LOG_FILE="$LOG_DIR/$(date +%Y%m%d-%H%M%S).log"
    # On ne garde que les 10 dernières exécutions.
    ls -1t "$LOG_DIR"/*.log 2>/dev/null | tail -n +11 | xargs -r rm -f || true
    export _START_SH_TEE=1 _START_SH_LOG="$LOG_FILE"
    [[ -t 1 ]] && export _START_SH_COLOR=1
    bash "$0" ${ORIG_ARGS[@]+"${ORIG_ARGS[@]}"} 2>&1 | tee -a "$LOG_FILE"
    exit "${PIPESTATUS[0]}"
fi
LOG_FILE="${_START_SH_LOG:-$LOG_DIR/$(date +%Y%m%d-%H%M%S).log}"

# ---------------------------------------------------------------------------
# Pré-requis
# ---------------------------------------------------------------------------

log "Pré-requis"

MISSING=()
for tool in curl tar gzip git jq sha256sum; do
    have "$tool" || MISSING+=("$tool")
done
[[ ${#MISSING[@]} -eq 0 ]] || die "outils requis absents : ${MISSING[*]} (et pas de sudo pour les installer)"
ok "curl, tar, gzip, git, jq, sha256sum présents"

# Node ne publie pas de tarball .tar.gz pour toutes les plateformes, mais les
# builds linux-x64/arm64 en ont un — indispensable ici car `xz` est absent.
case "$(uname -m)" in
    x86_64)        NODE_ARCH=x64   ; GH_ARCH=amd64 ;;
    aarch64|arm64) NODE_ARCH=arm64 ; GH_ARCH=arm64 ;;
    *) die "architecture non supportée : $(uname -m)" ;;
esac
ok "Ubuntu $(. /etc/os-release; echo "$VERSION_ID") · $(uname -m) · user $(whoami) · HOME=$HOME"

have sudo && sudo -n true 2>/dev/null \
    && ok "sudo disponible (non utilisé : tout reste en userland)" \
    || skip "pas de sudo — installation userland sous $PREFIX"

export PATH="$BIN_DIR:$OPT_DIR/node-current/bin:$OPT_DIR/llama-current:$NPM_PREFIX/bin:$PATH"

# ---------------------------------------------------------------------------
# Mode --list
# ---------------------------------------------------------------------------

if [[ $LIST_ONLY -eq 1 ]]; then
    log "État des composants"
    printf '  %-8s %-12s %s\n' COMPOSANT ÉTAT VERSION
    printf '  %-8s %-12s %s\n' -------- ---- -------
    for c in "${ALL_COMPONENTS[@]}"; do
        case "$c" in
            uv)     have uv     && v="$(uv --version | awk '{print $2}')"        || v="" ;;
            python) have uv     && v="$(uv python list --only-installed 2>/dev/null | head -1 | awk '{print $1}' | cut -d/ -f1)" || v="" ;;
            node)   have node   && v="$(node --version)"                         || v="" ;;
            gh)     have gh     && v="$(gh --version | head -1 | awk '{print $3}')" || v="" ;;
            hf)     have hf     && v="$(hf version 2>/dev/null | tail -1 | sed 's/.*=//')" || v="" ;;
            llama)  have llama-server && v="$(llama-server --version 2>&1 | head -1 | awk '{print $2}')" || v="" ;;
            pi)     have pi     && v="$(pi --version 2>/dev/null)"                         || v="" ;;
            git)    v="$(git config --global user.email 2>/dev/null || true)" ;;
        esac
        if [[ -n "$v" ]]; then
            printf '  %-8s %s%-12s%s %s\n' "$c" "$C_OK" installé "$C_OFF" "$v"
        else
            printf '  %-8s %s%-12s%s\n' "$c" "$C_WARN" absent "$C_OFF"
        fi
    done
    exit 0
fi

# ---------------------------------------------------------------------------
# Environnement shell
# ---------------------------------------------------------------------------
# L'environnement est écrit dans un fichier autonome, puis accroché depuis
# ~/.bashrc ET ~/.profile. Le ~/.bashrc d'Ubuntu commence par
#     [ -z "$PS1" ] && return
# donc tout ce qui est ajouté en fin de fichier est ignoré par les shells non
# interactifs (scripts, `ssh hote cmd`, tâches CI). Passer aussi par ~/.profile
# couvre les shells de login.

log "Environnement shell"

ENV_FILE="$PREFIX/share/start-sh/env.sh"
BEGIN_MARK="# >>> start.sh env >>>"
END_MARK="# <<< start.sh env <<<"

mkdir -p "$(dirname "$ENV_FILE")"
cat > "$ENV_FILE" <<'EOF'
# Généré par start.sh — ne pas modifier, le fichier est réécrit à chaque exécution.

export NODE_HOME="$HOME/.local/opt/node-current"
export NPM_CONFIG_PREFIX="$HOME/.local/npm-global"
export LLAMA_HOME="$HOME/.local/opt/llama-current"

# Xet : transferts Hugging Face haute performance.
# (Remplace HF_HUB_ENABLE_HF_TRANSFER, dépréciée et bruyante.)
export HF_XET_HIGH_PERFORMANCE=1

# Ajout au PATH sans doublon : les shells imbriqués resourcent ce fichier.
_start_sh_path_add() {
    case ":$PATH:" in
        *":$1:"*) ;;
        *) PATH="$1:$PATH" ;;
    esac
}
_start_sh_path_add "$NPM_CONFIG_PREFIX/bin"
_start_sh_path_add "$NODE_HOME/bin"
_start_sh_path_add "$LLAMA_HOME"
_start_sh_path_add "$HOME/.local/bin"
export PATH
unset -f _start_sh_path_add
EOF

# Pose (ou repose) dans un fichier rc le bloc géré qui source $ENV_FILE.
install_rc_hook() {
    local rc="$1"
    [[ -f "$rc" ]] || : > "$rc"

    # Retire l'ancien bloc et les résidus des versions antérieures, pour que le
    # fichier ne dérive pas au fil des exécutions.
    awk -v b="$BEGIN_MARK" -v e="$END_MARK" '
        $0 == b { skip = 1; next }
        $0 == e { skip = 0; next }
        skip    { next }
        /^export HF_HUB_ENABLE_HF_TRANSFER=/ { next }   # v1 : variable dépréciée
        { print }
    ' "$rc" > "$rc.start-sh.tmp" && mv "$rc.start-sh.tmp" "$rc"

    {
        printf '\n%s\n' "$BEGIN_MARK"
        printf '%s\n' '[ -f "$HOME/.local/share/start-sh/env.sh" ] && . "$HOME/.local/share/start-sh/env.sh"'
        printf '%s\n' "$END_MARK"
    } >> "$rc"
}

install_rc_hook "$HOME/.bashrc"
install_rc_hook "$HOME/.profile"

ok "environnement écrit dans $ENV_FILE, accroché depuis ~/.bashrc et ~/.profile"

# uv
# ---------------------------------------------------------------------------

if wanted uv; then
    log "uv"
    if [[ $FORCE -eq 1 ]] || ! have uv; then
        # L'installeur officiel respecte UV_INSTALL_DIR et n'exige aucun droit root.
        UV_INSTALL_DIR="$BIN_DIR" INSTALLER_NO_MODIFY_PATH=1 \
            fetch https://astral.sh/uv/install.sh | sh >/dev/null
        hash -r
        have uv || die "uv introuvable après installation"
        ok "installé : $(uv --version)"
    else
        before="$(uv --version | awk '{print $2}')"
        if uv self update >/dev/null 2>&1; then
            after="$(uv --version | awk '{print $2}')"
            [[ "$before" == "$after" ]] && skip "déjà à jour ($after)" || ok "mis à jour : $before → $after"
        else
            skip "déjà présent ($before) — self update indisponible"
        fi
    fi
fi

# ---------------------------------------------------------------------------
# Python (géré par uv)
# ---------------------------------------------------------------------------

if wanted python; then
    log "Python"
    if [[ $FORCE -eq 1 ]] || ! uv python list --only-installed 2>/dev/null | grep -q .; then
        uv python install >/dev/null
        ok "installé : $(uv run --no-project python --version 2>/dev/null || echo 'via uv')"
    else
        skip "déjà présent : $(uv python list --only-installed | head -1 | awk '{print $1}' | cut -d/ -f1)"
    fi
fi

# ---------------------------------------------------------------------------
# Node.js + npm
# ---------------------------------------------------------------------------

if wanted node; then
    log "Node.js ($NODE_CHANNEL)"

    case "$NODE_CHANNEL" in
        lts)    NODE_VERSION="$(fetch https://nodejs.org/dist/index.json | jq -r '[.[] | select(.lts != false)][0].version')" ;;
        latest) NODE_VERSION="$(fetch https://nodejs.org/dist/index.json | jq -r '.[0].version')" ;;
        *)      NODE_VERSION="v${NODE_CHANNEL#v}" ;;
    esac
    [[ "$NODE_VERSION" == v* ]] || die "impossible de résoudre la version de Node ($NODE_CHANNEL)"

    NODE_DIR="$OPT_DIR/node-$NODE_VERSION"
    NODE_LINK="$OPT_DIR/node-current"

    if [[ $FORCE -eq 1 || ! -x "$NODE_DIR/bin/node" ]]; then
        TARBALL="node-$NODE_VERSION-linux-$NODE_ARCH.tar.gz"
        TMP="$(tmpdir)/node"; mkdir -p "$TMP"

        log "téléchargement de $TARBALL"
        fetch "https://nodejs.org/dist/$NODE_VERSION/$TARBALL" > "$TMP/$TARBALL"
        verify_checksum "$TMP/$TARBALL" "https://nodejs.org/dist/$NODE_VERSION/SHASUMS256.txt" "$TARBALL"
        ok "checksum vérifié"

        rm -rf "$NODE_DIR"; mkdir -p "$NODE_DIR"
        tar -xzf "$TMP/$TARBALL" -C "$NODE_DIR" --strip-components=1
        rm -rf "$TMP"
        ok "extrait dans $NODE_DIR"
    else
        skip "$NODE_VERSION déjà installé"
    fi

    # Lien stable : le PATH pointe ici, les upgrades ne le cassent pas.
    ln -sfn "$NODE_DIR" "$NODE_LINK"

    # Les paquets npm globaux vivent hors de l'arborescence Node : ils survivent
    # aux montées de version. (v1 les perdait à chaque upgrade.)
    mkdir -p "$NPM_PREFIX/bin" "$NPM_PREFIX/lib"
    export NPM_CONFIG_PREFIX="$NPM_PREFIX"

    # v1 posait des liens individuels dans ~/.local/bin ; le PATH suffit désormais.
    for stale in node npm npx corepack; do
        [[ -L "$BIN_DIR/$stale" ]] && rm -f "$BIN_DIR/$stale"
    done

    # Purge des versions précédentes.
    for old in "$OPT_DIR"/node-v*; do
        [[ -d "$old" && "$old" != "$NODE_DIR" ]] && { rm -rf "$old"; skip "ancienne version supprimée : $(basename "$old")"; }
    done

    hash -r
    npm config set fund false >/dev/null 2>&1 || true
    ok "node $(node --version) · npm $(npm --version) · paquets globaux dans $NPM_PREFIX"
fi

# ---------------------------------------------------------------------------
# GitHub CLI
# ---------------------------------------------------------------------------

if wanted gh; then
    log "GitHub CLI ($GH_CHANNEL)"

    if [[ "$GH_CHANNEL" == "latest" ]]; then
        GH_VERSION="$(fetch https://api.github.com/repos/cli/cli/releases/latest | jq -r .tag_name)"
        GH_VERSION="${GH_VERSION#v}"
    else
        GH_VERSION="${GH_CHANNEL#v}"
    fi
    [[ -n "$GH_VERSION" && "$GH_VERSION" != "null" ]] || die "impossible de résoudre la version de gh"

    GH_DIR="$OPT_DIR/gh-$GH_VERSION"

    if [[ $FORCE -eq 1 || ! -x "$GH_DIR/bin/gh" ]]; then
        GH_TAR="gh_${GH_VERSION}_linux_${GH_ARCH}.tar.gz"
        BASE="https://github.com/cli/cli/releases/download/v${GH_VERSION}"
        TMP="$(tmpdir)/gh"; mkdir -p "$TMP"

        log "téléchargement de $GH_TAR"
        fetch "$BASE/$GH_TAR" > "$TMP/$GH_TAR"
        verify_checksum "$TMP/$GH_TAR" "$BASE/gh_${GH_VERSION}_checksums.txt" "$GH_TAR"
        ok "checksum vérifié"

        rm -rf "$GH_DIR"; mkdir -p "$GH_DIR"
        tar -xzf "$TMP/$GH_TAR" -C "$GH_DIR" --strip-components=1
        rm -rf "$TMP"

        ln -sfn "$GH_DIR/bin/gh" "$BIN_DIR/gh"

        # Page de manuel et complétion, si le PATH/MANPATH les expose.
        [[ -d "$GH_DIR/share/man/man1" ]] && {
            mkdir -p "$PREFIX/share/man/man1"
            cp -f "$GH_DIR"/share/man/man1/*.1 "$PREFIX/share/man/man1/" 2>/dev/null || true
        }

        for old in "$OPT_DIR"/gh-*; do
            [[ -d "$old" && "$old" != "$GH_DIR" ]] && rm -rf "$old"
        done

        hash -r
        ok "installé : $(gh --version | head -1)"
    else
        skip "$GH_VERSION déjà installé"
    fi
fi

# ---------------------------------------------------------------------------
# Hugging Face CLI
# ---------------------------------------------------------------------------
# Installé comme outil isolé : uv lui crée son propre venv et expose le binaire
# dans ~/.local/bin, sans polluer l'environnement Python du projet.
# La commande s'appelle `hf` ; `huggingface-cli` est l'ancien nom, déprécié.

if wanted hf; then
    log "Hugging Face CLI"
    if [[ $FORCE -eq 1 ]] || ! have hf; then
        uv tool install --quiet --force "huggingface_hub[cli]"
        hash -r
        have hf || die "hf introuvable après installation"
        ok "installé : $(hf version 2>/dev/null | tail -1)"
    else
        uv tool upgrade --quiet huggingface_hub >/dev/null 2>&1 || true
        skip "déjà présent : $(hf version 2>/dev/null | tail -1)"
    fi
fi

# ---------------------------------------------------------------------------
# llama.cpp
# ---------------------------------------------------------------------------
# Binaires officiels (llama-server, llama-cli, ...) publiés sur GitHub. Pas de
# manifeste de checksums séparé comme pour Node/gh : on vérifie le tarball via
# le champ "digest" que l'API GitHub renvoie pour chaque asset.

if wanted llama; then
    log "llama.cpp ($LLAMA_CHANNEL)"

    if [[ "$LLAMA_CHANNEL" == "latest" ]]; then
        LLAMA_JSON="$(fetch "https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=15" \
            | jq -c --arg pat "bin-ubuntu-${NODE_ARCH}\\.tar\\.gz\$" \
                '[.[] | select([.assets[].name] | any(test($pat)))][0] // empty')"
    else
        LLAMA_TAG="${LLAMA_CHANNEL#b}"
        LLAMA_JSON="$(fetch "https://api.github.com/repos/ggml-org/llama.cpp/releases/tags/b${LLAMA_TAG}")"
    fi
    [[ -n "$LLAMA_JSON" && "$LLAMA_JSON" != "null" ]] \
        || die "aucune release llama.cpp avec binaire ubuntu-$NODE_ARCH trouvée ($LLAMA_CHANNEL)"

    LLAMA_VERSION="$(jq -r '.tag_name' <<<"$LLAMA_JSON")"
    LLAMA_ASSET="llama-${LLAMA_VERSION}-bin-ubuntu-${NODE_ARCH}.tar.gz"
    LLAMA_URL="$(jq -r --arg n "$LLAMA_ASSET" '.assets[] | select(.name == $n) | .browser_download_url' <<<"$LLAMA_JSON")"
    LLAMA_DIGEST="$(jq -r --arg n "$LLAMA_ASSET" '.assets[] | select(.name == $n) | .digest // empty' <<<"$LLAMA_JSON")"
    [[ -n "$LLAMA_URL" ]] || die "asset $LLAMA_ASSET introuvable dans la release $LLAMA_VERSION"

    LLAMA_DIR="$OPT_DIR/llama-$LLAMA_VERSION"
    LLAMA_LINK="$OPT_DIR/llama-current"

    if [[ $FORCE -eq 1 || ! -x "$LLAMA_DIR/llama-server" ]]; then
        TMP="$(tmpdir)/llama"; mkdir -p "$TMP"

        log "téléchargement de $LLAMA_ASSET"
        fetch "$LLAMA_URL" > "$TMP/$LLAMA_ASSET"

        if [[ -n "$LLAMA_DIGEST" ]]; then
            printf '%s  %s\n' "${LLAMA_DIGEST#sha256:}" "$LLAMA_ASSET" > "$TMP/expected.txt"
            ( cd "$TMP" && sha256sum -c expected.txt >/dev/null 2>&1 ) \
                || die "CHECKSUM INVALIDE pour $LLAMA_ASSET — téléchargement corrompu ou altéré, abandon"
            ok "checksum vérifié"
        else
            warn "digest indisponible pour $LLAMA_ASSET — intégrité non vérifiée"
        fi

        rm -rf "$LLAMA_DIR"; mkdir -p "$LLAMA_DIR"
        tar -xzf "$TMP/$LLAMA_ASSET" -C "$LLAMA_DIR" --strip-components=1
        rm -rf "$TMP"
        ok "extrait dans $LLAMA_DIR"
    else
        skip "$LLAMA_VERSION déjà installé"
    fi

    ln -sfn "$LLAMA_DIR" "$LLAMA_LINK"

    for old in "$OPT_DIR"/llama-b*; do
        [[ -d "$old" && "$old" != "$LLAMA_DIR" ]] && { rm -rf "$old"; skip "ancienne version supprimée : $(basename "$old")"; }
    done

    # Ce conteneur n'a ni libgomp1 (dépendance OpenMP de gcc) ni apt/sudo pour
    # l'installer. On récupère alors le .deb officiel Ubuntu (SHA256 vérifié
    # depuis l'index de paquets signé) et on ne copie QUE le .so à côté des
    # binaires llama : leur RPATH ($ORIGIN) le trouve sans toucher au PATH ni
    # à LD_LIBRARY_PATH, et sans rien installer sur le système.
    if have dpkg-deb && [[ ! -f "$LLAMA_LINK/libgomp.so.1" ]] \
        && ldd "$LLAMA_LINK/llama-server" 2>/dev/null | grep -q 'libgomp\.so\.1 => not found'; then
        log "libgomp1 (dépendance manquante de llama.cpp)"
        UBUNTU_CODENAME="$(. /etc/os-release; echo "$VERSION_CODENAME")"
        case "$GH_ARCH" in
            amd64) DEB_MIRROR="http://archive.ubuntu.com/ubuntu" ;;
            *)     DEB_MIRROR="http://ports.ubuntu.com/ubuntu-ports" ;;
        esac
        TMP="$(tmpdir)/libgomp"; mkdir -p "$TMP"

        if fetch "$DEB_MIRROR/dists/$UBUNTU_CODENAME/main/binary-$GH_ARCH/Packages.gz" > "$TMP/Packages.gz" 2>/dev/null \
            && gunzip -c "$TMP/Packages.gz" > "$TMP/Packages" 2>/dev/null; then
            LIBGOMP_META="$(awk '/^Package: libgomp1$/{f=1} f{print} f&&/^$/{exit}' "$TMP/Packages")"
            DEB_PATH="$(awk '/^Filename: /{print $2}' <<<"$LIBGOMP_META")"
            DEB_SHA256="$(awk '/^SHA256: /{print $2}' <<<"$LIBGOMP_META")"
        fi

        if [[ -n "${DEB_PATH:-}" && -n "${DEB_SHA256:-}" ]]; then
            fetch "$DEB_MIRROR/$DEB_PATH" > "$TMP/libgomp1.deb"
            if printf '%s  libgomp1.deb\n' "$DEB_SHA256" | ( cd "$TMP" && sha256sum -c - >/dev/null 2>&1 ); then
                dpkg-deb -x "$TMP/libgomp1.deb" "$TMP/extracted"
                LIBGOMP_SO="$(find "$TMP/extracted" -name 'libgomp.so.1*' -type f | head -1)"
                if [[ -n "$LIBGOMP_SO" ]]; then
                    cp -f "$LIBGOMP_SO" "$LLAMA_LINK/libgomp.so.1"
                    ok "libgomp.so.1 vendorisé depuis le paquet Ubuntu officiel (checksum vérifié)"
                else
                    warn "libgomp.so.1 absent du paquet téléchargé — llama-server risque de ne pas démarrer"
                fi
            else
                warn "checksum invalide pour libgomp1.deb — non installé, llama-server risque de ne pas démarrer"
            fi
        else
            warn "paquet libgomp1 introuvable pour $UBUNTU_CODENAME/$GH_ARCH — llama-server risque de ne pas démarrer"
        fi
        rm -rf "$TMP"
    fi

    hash -r
    ok "installé : $LLAMA_VERSION ($LLAMA_LINK)"
fi

# ---------------------------------------------------------------------------
# pi-coding-agent
# ---------------------------------------------------------------------------
# CLI d'agent de codage IA (earendil-works/pi), distribué comme paquet npm.
# Installé en global dans NPM_PREFIX, au même titre que tout autre paquet npm
# global — aucun venv ni gestionnaire dédié nécessaire.

if wanted pi; then
    log "pi-coding-agent"
    if [[ $FORCE -eq 1 ]] || ! have pi; then
        npm install --global --ignore-scripts @earendil-works/pi-coding-agent >/dev/null
        hash -r
        have pi || die "pi introuvable après installation"
        ok "installé : $(pi --version 2>/dev/null)"
    else
        npm install --global --ignore-scripts @earendil-works/pi-coding-agent >/dev/null 2>&1 || true
        skip "déjà présent : $(pi --version 2>/dev/null)"
    fi
fi

# ---------------------------------------------------------------------------
# git
# ---------------------------------------------------------------------------

if wanted git; then
    log "git"

    # `git config <clé> <valeur>` remplace la valeur ; on n'utilise jamais --add
    # pour une clé mono-valeur, sinon les entrées s'accumulent à chaque exécution.
    [[ -n "$GIT_USER_EMAIL" ]] && git config --global user.email "$GIT_USER_EMAIL"
    [[ -n "$GIT_USER_NAME"  ]] && git config --global user.name  "$GIT_USER_NAME"

    git config --global init.defaultBranch main
    git config --global pull.rebase true
    git config --global push.autoSetupRemote true
    git config --global rebase.autoStash true
    git config --global diff.colorMoved zebra
    git config --global core.editor "code-server --wait"

    # v1 ajoutait `safe.directory = *` à chaque exécution : entrées dupliquées, et
    # la protection contre les dépôts appartenant à autrui désactivée partout.
    # On nettoie et on limite la dérogation au répertoire de travail.
    if git config --global --get-all safe.directory 2>/dev/null | grep -qx '\*'; then
        git config --global --unset-all safe.directory || true
        warn "safe.directory='*' hérité de v1 supprimé (portée trop large)"
    fi
    if ! git config --global --get-all safe.directory 2>/dev/null | grep -qxF "$HOME/workspace"; then
        git config --global --add safe.directory "$HOME/workspace"
    fi

    ok "email: $(git config --global user.email 2>/dev/null || echo '—')"
    if [[ -z "$(git config --global user.name 2>/dev/null || true)" ]]; then
        warn "user.name non défini — lance : git config --global user.name \"Ton Nom\""
    else
        ok "nom: $(git config --global user.name)"
    fi

    have gh && ! gh auth status >/dev/null 2>&1 \
        && warn "gh non authentifié — lance : gh auth login && gh auth setup-git"
fi

# ---------------------------------------------------------------------------
# Récapitulatif
# ---------------------------------------------------------------------------

echo
log "Récapitulatif"
printf '  %-8s %s\n' uv     "$(uv --version 2>/dev/null | awk '{print $2}' || echo '—')"
printf '  %-8s %s\n' python "$(uv python list --only-installed 2>/dev/null | head -1 | awk '{print $1}' | cut -d/ -f1 || echo '—')"
printf '  %-8s %s\n' node   "$(node --version 2>/dev/null || echo '—')"
printf '  %-8s %s\n' npm    "$(npm --version 2>/dev/null || echo '—')"
printf '  %-8s %s\n' gh     "$(gh --version 2>/dev/null | head -1 | awk '{print $3}' || echo '—')"
printf '  %-8s %s\n' hf     "$(hf version 2>/dev/null | tail -1 | sed 's/.*=//' || echo '—')"
printf '  %-8s %s\n' llama  "$(llama-server --version 2>&1 | head -1 | awk '{print $2}' || echo '—')"
printf '  %-8s %s\n' pi     "$(pi --version 2>/dev/null || echo '—')"
printf '  %-8s %s\n' git    "$(git --version | awk '{print $3}')"

if [[ ${#WARNINGS[@]} -gt 0 ]]; then
    echo
    log "${#WARNINGS[@]} point(s) d'attention"
    for w in "${WARNINGS[@]}"; do printf '  %s!%s %s\n' "$C_WARN" "$C_OFF" "$w"; done
fi

echo
log "Étapes interactives restantes"
echo "  source ~/.bashrc          # recharger le PATH dans ce shell"
echo "  gh auth login             # puis: gh auth setup-git"
echo "  hf auth login"
echo
printf '%s  ✓%s environnement prêt %s(journal : %s)%s\n' "$C_OK" "$C_OFF" "$C_DIM" "$LOG_FILE" "$C_OFF"
