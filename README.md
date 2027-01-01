# devbox-init

Ta machine de dev perso, dans un conteneur sur ton serveur Coolify. Elle démarre
avec les outils déjà installés ; tu te connectes à GitHub et Hugging Face **une seule
fois** (`devbox-login`) et tout reste en place. Tu y travailles **dans le navigateur**
(code-server, c'est-à-dire VS Code dans une page web), depuis n'importe quel ordinateur,
et tu y clones ce que tu veux.

## Ce qu'il y a dedans

Image `ghcr.io/mandresyandri/devbox`, construite par GitHub Actions
([`.github/workflows/image.yml`](.github/workflows/image.yml)) à chaque modification
et chaque lundi (pour suivre les nouvelles versions des outils).

- **Outils :** uv + Python, Node.js LTS + npm, GitHub CLI, Hugging Face CLI (`hf`),
  llama.cpp (`llama-server`, `llama-cli`…), pi, AWS CLI v2 (`aws`), Clever Tools
  (`clever`), git-lfs, build-essential, zsh, tmux, vim, nano, htop, rsync, client Docker (moteur [optionnel](#docker-dans-la-devbox-optionnel)).
- **git :** passe par `gh` pour s'authentifier (pas de mot de passe à taper), identité
  déduite de ton compte GitHub, réglages pratiques (`pull.rebase`,
  `push.autoSetupRemote`, `init.defaultBranch main`…).
- **Accès :** dans le navigateur, sur le domaine que Coolify génère (code-server, port 8443).

## Lancer ta machine dans Coolify

1. *New Resource → Docker Compose*, colle [`docker-compose.yml`](docker-compose.yml).
   Dans *Edit Compose File*, décoche **Escape special characters in labels** (pour les
   [ports de dev](#ports-de-dev)), puis *Deploy*. Rien d'autre à remplir.
2. Comme avec le modèle « Code Server » de Coolify, le **mot de passe** de la page et
   celui de **sudo** sont générés au premier déploiement. Tu les trouves dans
   *Service configuration* (bouton copier, œil pour afficher). Pour en changer,
   modifie la valeur et redéploie. Ton navigateur peut retenir celui de la page.
3. Ouvre le domaine généré par Coolify et colle le mot de passe.
4. Dans le terminal, **une seule fois** :

   ```bash
   devbox-login
   ```

   - **GitHub** : un code s'affiche, tu le valides sur github.com, pas de token à créer.
     git et `gh` marchent ensuite sans rien demander, et ton nom/email git sont réglés.
   - **Hugging Face** : la commande propose `hf auth login` (là, HF demande un token,
     à coller une fois).

   Les connexions sont gardées dans ton home : elles survivent aux redémarrages et aux
   mises à jour de l'image.

Les messages de démarrage apparaissent dans les logs du conteneur, préfixés par
`[devbox]` : ils disent notamment si GitHub et Hugging Face sont connectés.

### AWS et Clever Cloud (si tu t'en sers)

À lancer une fois aussi, la connexion est gardée dans ton home :

| Service | Commande | Ce qui se passe |
|---|---|---|
| Clever Cloud | `clever login` | une adresse s'affiche, ouvre-la dans ton navigateur et valide |
| AWS | `aws login --remote` | une adresse s'affiche, puis tu colles le code obtenu |

Pour AWS, `--remote` est nécessaire : sans lui, la connexion attend un navigateur ouvert
dans la devbox elle-même. Avec un portail SSO d'entreprise, utilise plutôt
`aws configure sso --use-device-code`.

### Variables optionnelles

Dans *Environment Variables*, si tu en as besoin :

| Variable | Rôle |
|---|---|
| `DEVBOX_SHELL` | `bash` (défaut) ou `zsh` |
| `GH_TOKEN` / `HF_TOKEN` | tokens, si tu préfères ça à `devbox-login` |
| `GIT_USER_NAME` / `GIT_USER_EMAIL` | sinon déduits du compte GitHub (email *noreply*) |
| `DOTFILES_REPO` / `DOTFILES_BRANCH` | repo de dotfiles, voir plus bas |
| `DEVBOX_DOCKER` | `0` (défaut) ou `1` pour avoir Docker, voir plus bas |
| `DEVBOX_MEMORY` / `DEVBOX_CPUS` | plafonds de la devbox (`6g` / `4`) |
| `DEVBOX_DOCKER_MEMORY` / `DEVBOX_DOCKER_CPUS` | plafonds de Docker, en plus de ceux de la devbox (`4g` / `4`) |

### Tu as déjà une ressource « Code Server » de Coolify ?

Pas besoin d'en recréer une : dans la ressource, *Edit Compose File*, remplace la ligne
`image:` par `image: ghcr.io/mandresyandri/devbox:latest`, puis redéploie. Tu gardes
ton domaine, tes mots de passe et ton volume.

Si tu avais lancé l'ancien `start.sh` dans ce volume, retire de `~/.bashrc` et
`~/.profile` le bloc entre `# >>> start.sh env >>>` et `# <<< start.sh env <<<` :
sinon les anciennes versions de Node, gh, etc. passent avant celles de l'image.

### Mémoire : une enveloppe commune

Les plafonds ci-dessus sont larges et peuvent dépasser la machine une fois additionnés.
Ce qui protège le serveur, c'est une enveloppe partagée par toutes les devbox, à créer
**une fois** sur le serveur dans `/etc/systemd/system/devbox.slice` (exemple pour 12 Go
et 6 cœurs) :

```ini
[Unit]
Description=Enveloppe commune des devbox

[Slice]
MemoryMax=8500M
MemorySwapMax=2G
CPUQuota=500%
CPUWeight=50
```

puis `sudo systemctl daemon-reload && sudo systemctl start devbox.slice`. Si toutes les
devbox réunies dépassent, un ou plusieurs programmes des devbox sont arrêtés, pas le reste
du serveur. Sans ce fichier, tout marche, mais seuls les plafonds par devbox s'appliquent.

## Ports de dev

Lance ton serveur (Vite, FastAPI, `docker compose up`…) et ouvre le port :

```
https://<port>-<domaine de la devbox>      ex. https://5173-devbox.exemple.fr
```

**Guides :** [lancer une app](docs/lancer-une-app.md) (Vite, Next.js, FastAPI, Django,
Docker…) et [dépannage](docs/depannage.md).

Aucun tunnel à lancer, même pour un port publié par Docker sur `127.0.0.1`. La page
demande le mot de passe de la devbox, une seule fois pour tous les ports. Dans le
terminal, tous ces ports répondent aussi sur `localhost`.

À savoir :

- il faut un DNS générique (`*.exemple.fr`) vers le serveur et un domaine de devbox à un
  seul niveau (`devbox.exemple.fr`), que couvre le certificat gratuit de Cloudflare. Le
  mode SSL doit être *Full*, pas *Full (strict)* : le serveur n'a pas de certificat
  propre à chaque port ;
- la session de la devbox est un cookie valable sur tout `exemple.fr` : n'y héberge pas
  de site auquel tu ne fais pas confiance. Tes apps de dev, elles, ne le reçoivent pas ;
- un webhook ou une app mobile ne passe pas la page de mot de passe ;
- un port publié sur `127.0.0.1` par Docker n'est relayé que jusqu'à 25535 ;
- Django, Next.js et Vite dans un conteneur demandent un petit réglage, voir le guide.

## Docker dans la devbox (optionnel)

Coupé par défaut. Pour l'activer sur une devbox : `DEVBOX_DOCKER=1` dans
*Environment Variables*, puis redéploie. `docker`, `docker build` et `docker compose`
marchent alors dans le terminal. Pour le couper : remets `0` et redéploie.

Un port publié (`-p 3000:3000`) répond sur `localhost:3000` dans la devbox, et à son
[adresse](#ports-de-dev) dans ton navigateur.

**C'est un moteur à part**, propre à cette devbox : il ne contrôle que ses propres
conteneurs, pas ceux du serveur ni ceux des autres devbox. Le socket Docker du serveur n'est jamais
monté : y donner accès reviendrait à donner les droits root sur tout le serveur. Le
moteur tourne sans root ni mode *privileged*, avec ses propres plafonds. Ses filtres
d'appels système (seccomp) sont en revanche levés, car Docker imbriqué en a besoin :
n'active l'option que là où elle sert.

À savoir :

- il faut un serveur **Ubuntu 24.04 ou plus récent** (profil AppArmor `rootlesskit`
  fourni par le système) ; ailleurs, le service `docker` refuse de démarrer ;
- les images et volumes Docker sont dans le volume `devbox-docker`, supprimé avec la
  ressource. Pour faire de la place avant : `docker system prune -a` ;
- `docker run --privileged` est refusé : les outils qui l'exigent (kind, par exemple) ne
  marchent pas ici ;
- monte des dossiers de ton home (`/config/...`), les seuls que le moteur voit ;
- `docker run --memory` et `--cpus` sont ignorés : ce sont les plafonds ci-dessus qui
  comptent, pour tous les conteneurs réunis. En cas de dépassement, le
  programme trop gourmand est arrêté, parfois avec le moteur lui-même : relance alors
  tes conteneurs.

## Tes configs : le repo dotfiles (optionnel)

Pas nécessaire au quotidien : ton home est persistant, donc ce que tu configures dans
la devbox (`~/.bashrc`, alias, extensions…) y reste. Un repo dotfiles sert à
**retrouver ta config si tu repars de zéro** (nouveau serveur, deuxième devbox).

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
Microsoft (Pylance, Copilot…) n'y sont pas.

## Ce qui est persistant

Tout `/config`, ton home : projets (`~/workspace`), connexions GitHub, Hugging Face,
AWS et Clever Cloud, `~/.gitconfig`, dotfiles, extensions et réglages code-server, et ce que tu
installes toi-même (`npm i -g`, `uv tool install`, `uv python install`). Les outils de
l'image, eux, sont remplacés à chaque mise à jour.

## Variante : des tokens au lieu de `devbox-login`

Si tu préfères ne rien taper dans la devbox (par exemple pour en recréer une souvent),
tu peux fournir les connexions en variables Coolify :

- `GH_TOKEN` : token GitHub *fine-grained* (*Settings → Developer settings →
  Fine-grained tokens*), avec les droits *Contents* (lecture/écriture), *Pull requests*,
  *Issues*, *Metadata* (et *Workflows* si tu modifies des GitHub Actions) ;
- `HF_TOKEN` : token Hugging Face.

Un token fourni en variable passe avant la connexion faite avec `devbox-login`. Il n'est
**jamais** mis dans l'image : il n'existe que dans les variables de la ressource Coolify.

## Construire l'image à la main

```bash
docker build -t devbox .
```

Options de build : `NODE_CHANNEL` (`lts`, `latest`, `22.11.0`), `LLAMA_CHANNEL`
(`latest` ou `b13054`), `INSTALL_LLAMA=false`, `INSTALL_PI=false`,
`INSTALL_AWS=false`, `INSTALL_CLEVER=false` (via `--build-arg`).
