# devbox-init

Un « Codespace » auto-hébergé : un conteneur code-server qui démarre avec les outils
déjà installés et **GitHub déjà connecté**. Plus besoin de lancer `start.sh` ni
`gh auth login` à chaque projet.

## Image devbox (recommandé)

Image `ghcr.io/mandresyandri/devbox`, construite par GitHub Actions
([`.github/workflows/image.yml`](.github/workflows/image.yml)) à chaque modification
et chaque lundi (pour suivre les nouvelles versions des outils).

**Déjà dedans :** uv + Python, Node.js LTS + npm, GitHub CLI, Hugging Face CLI (`hf`),
llama.cpp (`llama-server`, `llama-cli`…), pi, git-lfs, build-essential, et les réglages git
de `start.sh`.

### Lancer un workspace dans Coolify

1. *New Resource → Docker Compose Empty*, puis colle [`docker-compose.yml`](docker-compose.yml).
2. Dans *Environment Variables*, renseigne :

   | Variable | Rôle |
   |---|---|
   | `PASSWORD` | mot de passe de la page code-server |
   | `GH_TOKEN` | token GitHub *fine-grained* : git et `gh` marchent sans login |
   | `REPOS` | *(optionnel)* repos à cloner au démarrage, ex. `mandresyandri/cetolog autre/repo` |
   | `HF_TOKEN` | *(optionnel)* token Hugging Face |
   | `SUDO_PASSWORD` | *(optionnel)* active `sudo` dans le terminal |
   | `GIT_USER_NAME` / `GIT_USER_EMAIL` | *(optionnel)* sinon déduits du compte GitHub (email *noreply*) |

3. *Deploy*, puis ouvre le domaine généré par Coolify.

Au démarrage, [`devbox/init-devbox.sh`](devbox/init-devbox.sh) vérifie le token,
règle l'identité git et clone les repos de `REPOS` dans `/config/workspace`
(ceux déjà présents ne sont pas touchés). Les messages apparaissent dans les logs
du conteneur, préfixés par `[devbox]`.

### Ce qui est persistant

Tout ce qui est dans `/config` (le volume) : tes projets (`/config/workspace`),
les extensions et réglages de code-server, ton `~/.gitconfig`, les paquets
`npm i -g` et `uv tool install` que tu ajoutes. Les outils de l'image, eux, sont
remplacés à chaque mise à jour de l'image.

### Le token GitHub

Crée-le dans *GitHub → Settings → Developer settings → Fine-grained tokens*.
Droits utiles : *Contents* (lecture/écriture), *Pull requests*, *Issues*, *Metadata*
(et *Workflows* si tu modifies des GitHub Actions). Choisis une date d'expiration :
quand il expire, les logs le signalent et il suffit de le remplacer dans Coolify.

Il n'est **jamais** mis dans l'image : il n'existe que dans les variables de la
ressource Coolify.

### Construire l'image à la main

```bash
docker build -t devbox .
```

Options de build : `NODE_CHANNEL` (`lts`, `latest`, `22.11.0`), `LLAMA_CHANNEL`
(`latest` ou `b13054`), `INSTALL_LLAMA=false`, `INSTALL_PI=false`
(via `--build-arg`).

---

# start.sh (sans Docker)

Pour un conteneur code-server existant qu'on ne peut pas reconstruire.

Provisionnement de l'environnement de développement de ce conteneur code-server.
Un seul script, relançable à volonté, qui installe **uv (+ Python), Node.js, GitHub CLI,
Hugging Face CLI** et configure git — le tout **sans sudo**.
Pré-requis : 

```bash
chmod +x ./start.sh # permettre l'exécution du script dans le terminal
```
```bash
./start.sh
source ~/.bashrc
```

---

## 1. Contraintes de l'environnement

Ces contraintes expliquent la quasi-totalité des choix techniques du script.

| Contrainte | Conséquence |
|---|---|
| Aucun `sudo` (mot de passe requis) | Rien n'est installé via `apt` ; tout va dans `~/.local` |
| `HOME=/config`, user `abc` | Le seul emplacement persistant et inscriptible |
| `xz` absent de l'image | Node est récupéré en `.tar.gz`, jamais en `.tar.xz` |
| `python3` absent au départ | Python est fourni par uv, pas par le système |
| `~/.bashrc` sort tôt pour les shells non interactifs | L'environnement passe aussi par `~/.profile` |

Outils présents à l'origine et utilisés comme socle : `curl`, `tar`, `gzip`, `git`, `jq`, `sha256sum`.
Le script s'arrête immédiatement si l'un d'eux manque.

---

## 2. Utilisation

```bash
./start.sh                    # installe ou met à jour tout
./start.sh --list             # état des lieux, n'installe rien
./start.sh node gh            # ne traite que ces composants
./start.sh --force hf         # reconstruit le venv du CLI Hugging Face
./start.sh --help             # aide complète
```

### Composants

| Nom | Contenu |
|---|---|
| `uv` | Gestionnaire de paquets Python d'Astral |
| `python` | Interpréteur Python géré par uv |
| `node` | Node.js + npm, tarball officiel, checksum vérifié |
| `gh` | GitHub CLI, release officielle, checksum vérifié |
| `hf` | Hugging Face CLI, isolé dans son propre venv |
| `git` | Identité et réglages git |

Sans argument, tous les composants sont traités.

### Options

| Option | Effet |
|---|---|
| `-f`, `--force` | Réinstalle même si le composant est déjà présent |
| `-l`, `--list` | Affiche l'état de chaque composant et sort |
| `-q`, `--quiet` | N'affiche que les avertissements et les erreurs |
| `-h`, `--help` | Aide |
| `-V`, `--version` | Version du script |

### Variables d'environnement

| Variable | Défaut | Rôle |
|---|---|---|
| `PREFIX` | `$HOME/.local` | Racine d'installation |
| `NPM_PREFIX` | `$PREFIX/npm-global` | Paquets npm globaux |
| `NODE_CHANNEL` | `lts` | `lts`, `latest`, ou une version exacte (`22.11.0`) |
| `GH_CHANNEL` | `latest` | `latest` ou une version exacte |
| `GIT_USER_NAME` | *(vide)* | Nom pour git ; vide = réglage inchangé |
| `GIT_USER_EMAIL` | *(préconfiguré)* | Email pour git |

```bash
NODE_CHANNEL=latest ./start.sh node      # Node dernière version
PREFIX=/config/opt ./start.sh            # installer ailleurs
```

---

## 3. Où atterrissent les fichiers

```
~/.local/
├── bin/                      uv, uvx, gh, hf  (déjà dans le PATH)
├── opt/
│   ├── node-v24.19.0/        Node décompressé, une version à la fois
│   ├── node-current -> …     lien stable, cible du PATH
│   └── gh-2.97.0/
├── npm-global/               paquets `npm i -g`  ← hors de l'arbre Node
├── share/start-sh/env.sh     environnement shell généré
└── state/start-sh/*.log      journaux, 10 derniers conservés
```

`npm-global` est **délibérément hors** de l'arborescence Node : les paquets globaux
survivent ainsi aux montées de version de Node. Le lien `node-current` permet au PATH
de rester valide d'une version à l'autre.

---

## 4. Environnement shell

Le script écrit `~/.local/share/start-sh/env.sh`, puis accroche une ligne de `source`
dans `~/.bashrc` **et** `~/.profile`, entre deux marqueurs :

```bash
# >>> start.sh env >>>
[ -f "$HOME/.local/share/start-sh/env.sh" ] && . "$HOME/.local/share/start-sh/env.sh"
# <<< start.sh env <<<
```

Pourquoi les deux fichiers : le `~/.bashrc` d'Ubuntu commence par
`[ -z "$PS1" ] && return`, donc tout ce qui est ajouté en fin de fichier est ignoré
par les shells **non interactifs** — scripts, `ssh hôte cmd`, tâches CI. Passer aussi
par `~/.profile` couvre les shells de login.

Le fichier `env.sh` définit `NODE_HOME`, `NPM_CONFIG_PREFIX`, `HF_XET_HIGH_PERFORMANCE`
et complète le PATH via une fonction qui **évite les doublons** dans les shells imbriqués.

> Le bloc entre marqueurs est réécrit à chaque exécution : ne le modifie pas à la main.
> Pour personnaliser, édite plutôt tes propres lignes hors des marqueurs.

---

## 5. Garanties

**Idempotent.** Relançable indéfiniment sans dérive : les fichiers rc gardent un seul
bloc géré, `.gitconfig` une seule entrée par clé, et les anciennes versions de Node et
gh sont purgées à chaque mise à jour.

**Intégrité vérifiée.** Node et gh sont contrôlés au SHA256 contre leurs manifestes
officiels (`SHASUMS256.txt`, `gh_<version>_checksums.txt`). Un checksum invalide
interrompt le script. uv et le CLI Hugging Face passent par leurs installeurs officiels
(`astral.sh/uv/install.sh`, `uv tool install`).

**Code de sortie fiable.** `0` en cas de succès, `1` sur erreur — utilisable en CI.

**Journalisé.** Chaque exécution écrit dans `~/.local/state/start-sh/<horodatage>.log`.
Les 10 derniers journaux sont conservés.

**Sans effet de bord système.** Aucune écriture hors de `$HOME`, aucun `sudo`.

---

## 6. Réglages git appliqués

| Clé | Valeur | Raison |
|---|---|---|
| `user.email` / `user.name` | via variables | Identité des commits |
| `init.defaultBranch` | `main` | Évite l'avertissement à chaque `git init` |
| `pull.rebase` | `true` | Historique linéaire |
| `rebase.autoStash` | `true` | Rebase sans stash manuel |
| `push.autoSetupRemote` | `true` | `git push` seul suffit sur une branche neuve |
| `diff.colorMoved` | `zebra` | Distingue le code déplacé du code modifié |
| `core.editor` | `code-server --wait` | Messages de commit dans l'éditeur |
| `safe.directory` | `$HOME/workspace` | Portée limitée au répertoire de travail |

---

## 7. Étapes interactives restantes

Le script ne les fait pas : elles engagent tes comptes et demandent une saisie.

```bash
git config --global user.name "Ton Nom"   # ou GIT_USER_NAME=… ./start.sh git
gh auth login && gh auth setup-git
hf auth login
```

---

## 8. Dépannage

| Symptôme | Cause et remède |
|---|---|
| `command not found` après installation | Le shell courant a un PATH obsolète → `source ~/.bashrc` |
| Outil introuvable dans un script | Le script tourne en shell non interactif → l'invoquer avec `bash -l`, ou utiliser un chemin absolu |
| `CHECKSUM INVALIDE` | Téléchargement corrompu ou altéré. Relancer ; si ça persiste, ne pas contourner |
| Un composant refuse de se mettre à jour | `./start.sh --force <composant>` |
| Vérifier ce qui est installé | `./start.sh --list` |
| Comprendre une exécution passée | `ls -t ~/.local/state/start-sh/` |

---

## 9. Notes

- La commande Hugging Face s'appelle **`hf`**. `huggingface-cli` est l'ancien nom, déprécié.
- `HF_HUB_ENABLE_HF_TRANSFER` est dépréciée et provoque un avertissement à chaque appel ;
  le script utilise `HF_XET_HIGH_PERFORMANCE` à la place.
- Le CLI Hugging Face vit dans un venv isolé créé par `uv tool` : il ne pollue jamais
  l'environnement Python d'un projet.
