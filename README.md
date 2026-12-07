# devbox-init

Ta machine de dev perso, dans un conteneur sur ton serveur Coolify. Elle démarre
avec les outils déjà installés, **GitHub déjà connecté** et **tes configs déjà
appliquées** (dotfiles, shell, VS Code). Tu y travailles depuis le navigateur
(code-server) ou depuis VS Code sur ton Mac (SSH), et tu y clones ce que tu veux.

## Ce qu'il y a dedans

Image `ghcr.io/mandresyandri/devbox`, construite par GitHub Actions
([`.github/workflows/image.yml`](.github/workflows/image.yml)) à chaque modification
et chaque lundi (pour suivre les nouvelles versions des outils).

- **Outils :** uv + Python, Node.js LTS + npm, GitHub CLI, Hugging Face CLI (`hf`),
  llama.cpp (`llama-server`, `llama-cli`…), pi, git-lfs, build-essential, zsh, tmux,
  vim, nano, htop, rsync.
- **git :** connecté à GitHub par `GH_TOKEN`, identité déduite de ton compte, réglages
  pratiques (`pull.rebase`, `push.autoSetupRemote`, `init.defaultBranch main`…).
- **Accès :** code-server sur le port 8443 (domaine Coolify), SSH sur le port 2222.

## Lancer ta machine dans Coolify

1. *New Resource → Docker Compose Empty*, puis colle [`docker-compose.yml`](docker-compose.yml).
2. Dans *Environment Variables*, renseigne :

   | Variable | Rôle |
   |---|---|
   | `PASSWORD` | mot de passe de la page code-server |
   | `GH_TOKEN` | token GitHub *fine-grained* : git et `gh` marchent sans login |
   | `DOTFILES_REPO` | ton repo de dotfiles (`owner/repo` ou URL), voir plus bas |
   | `DEVBOX_SHELL` | `bash` (défaut) ou `zsh` |
   | `HF_TOKEN` | *(optionnel)* token Hugging Face |
   | `SUDO_PASSWORD` | *(optionnel)* active `sudo` dans le terminal |
   | `GIT_USER_NAME` / `GIT_USER_EMAIL` | *(optionnel)* sinon déduits du compte GitHub (email *noreply*) |
   | `SSH_AUTHORIZED_KEYS` | *(optionnel)* clés publiques en plus de celles de ton compte GitHub |
   | `DEVBOX_SSH` | `false` pour couper SSH |

3. *Deploy*, puis ouvre le domaine généré par Coolify.

Les messages de démarrage apparaissent dans les logs du conteneur, préfixés par `[devbox]`.

## Tes configs : le repo dotfiles

Comme dans GitHub Codespaces : `DOTFILES_REPO` est cloné dans `~/.dotfiles` et mis à
jour à chaque démarrage. Quand son contenu change :

- s'il contient un script `install.sh`, `install`, `bootstrap.sh`, `bootstrap`,
  `script/bootstrap`, `setup.sh`, `setup` ou `script/setup`, le premier trouvé est lancé ;
- sinon, ses fichiers `.*` (`.bashrc`, `.zshrc`, `.bash_aliases`, `.tmux.conf`…) sont liés
  dans ton home (un fichier existant est gardé en `*.avant-dotfiles`).

Pour VS Code, ajoute un dossier `vscode/` dans le repo :

```
dotfiles/
├── .zshrc
├── .bash_aliases
└── vscode/
    ├── settings.json        copié dans les réglages de code-server
    ├── keybindings.json     idem
    └── extensions.txt       une extension par ligne, installées si absentes
```

Les extensions viennent d'[Open VSX](https://open-vsx.org) : quelques extensions
Microsoft (Pylance, Copilot…) n'y sont pas. Côté VS Code desktop en SSH, ce sont tes
réglages synchronisés habituels qui s'appliquent.

## Se connecter depuis VS Code sur ton Mac (SSH)

Le conteneur accepte en SSH (port 2222, utilisateur `abc`, clé uniquement) **les clés
publiques de ton compte GitHub** et celles de `SSH_AUTHORIZED_KEYS`.

1. Crée une clé sur ton Mac (`ssh-keygen -t ed25519`) et ajoute la partie publique à ton
   compte GitHub (*Settings → SSH and GPG keys*), puis redémarre la ressource.
2. Dans `~/.ssh/config` sur ton Mac :

   ```
   Host devbox
       HostName <IP réelle du serveur, ou son nom Tailscale>
       Port 2222
       User abc
   ```

3. VS Code → *Remote-SSH: Connect to Host… → devbox*.

Le domaine passe par Cloudflare, qui ne laisse pas passer SSH : utilise l'IP réelle
du serveur (port 2222 ouvert) ou, mieux, Tailscale.

La devbox a aussi **sa propre clé SSH** (`~/.ssh/id_ed25519`, créée au premier
démarrage, affichée dans les logs) pour aller vers tes autres serveurs.

## Ce qui est persistant

Tout `/config`, ton home : projets (`~/workspace`), dotfiles, `~/.gitconfig`, clés SSH,
extensions et réglages code-server, et ce que tu installes toi-même (`npm i -g`,
`uv tool install`, `uv python install`). Les outils de l'image, eux, sont remplacés à
chaque mise à jour.

## Le token GitHub

Crée-le dans *GitHub → Settings → Developer settings → Fine-grained tokens*.
Droits utiles : *Contents* (lecture/écriture), *Pull requests*, *Issues*, *Metadata*
(et *Workflows* si tu modifies des GitHub Actions). Choisis une date d'expiration :
quand il expire, les logs le signalent et il suffit de le remplacer dans Coolify.

Il n'est **jamais** mis dans l'image : il n'existe que dans les variables de la
ressource Coolify.

## Construire l'image à la main

```bash
docker build -t devbox .
```

Options de build : `NODE_CHANNEL` (`lts`, `latest`, `22.11.0`), `LLAMA_CHANNEL`
(`latest` ou `b13054`), `INSTALL_LLAMA=false`, `INSTALL_PI=false`
(via `--build-arg`).
