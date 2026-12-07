# devbox-init

Un « Codespace » auto-hébergé : un conteneur code-server qui démarre avec les outils
déjà installés et **GitHub déjà connecté**. Plus rien à installer ni de
`gh auth login` à faire à chaque projet.

## L'image

Image `ghcr.io/mandresyandri/devbox`, construite par GitHub Actions
([`.github/workflows/image.yml`](.github/workflows/image.yml)) à chaque modification
et chaque lundi (pour suivre les nouvelles versions des outils).

**Déjà dedans :** uv + Python, Node.js LTS + npm, GitHub CLI, Hugging Face CLI (`hf`),
llama.cpp (`llama-server`, `llama-cli`…), pi, git-lfs, build-essential, et des réglages git
pratiques (`pull.rebase`, `push.autoSetupRemote`, `init.defaultBranch main`…).

## Lancer un workspace dans Coolify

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

## Ce qui est persistant

Tout ce qui est dans `/config` (le volume) : tes projets (`/config/workspace`),
les extensions et réglages de code-server, ton `~/.gitconfig`, les paquets
`npm i -g` et `uv tool install` que tu ajoutes. Les outils de l'image, eux, sont
remplacés à chaque mise à jour de l'image.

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
