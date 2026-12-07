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
  llama.cpp (`llama-server`, `llama-cli`…), pi, git-lfs, build-essential, zsh, tmux,
  vim, nano, htop, rsync.
- **git :** passe par `gh` pour s'authentifier (pas de mot de passe à taper), identité
  déduite de ton compte GitHub, réglages pratiques (`pull.rebase`,
  `push.autoSetupRemote`, `init.defaultBranch main`…).
- **Accès :** dans le navigateur, sur le domaine que Coolify génère (code-server, port 8443).

## Lancer ta machine dans Coolify

1. *New Resource → Docker Compose*, colle [`docker-compose.yml`](docker-compose.yml),
   puis *Deploy*. **Rien à remplir.**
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

### Variables optionnelles

Dans *Environment Variables*, si tu en as besoin :

| Variable | Rôle |
|---|---|
| `DEVBOX_SHELL` | `bash` (défaut) ou `zsh` |
| `GH_TOKEN` / `HF_TOKEN` | tokens, si tu préfères ça à `devbox-login` |
| `GIT_USER_NAME` / `GIT_USER_EMAIL` | sinon déduits du compte GitHub (email *noreply*) |
| `DOTFILES_REPO` / `DOTFILES_BRANCH` | repo de dotfiles, voir plus bas |

### Tu as déjà une ressource « Code Server » de Coolify ?

Pas besoin d'en recréer une : dans la ressource, *Edit Compose File*, remplace la ligne
`image:` par `image: ghcr.io/mandresyandri/devbox:latest`, puis redéploie. Tu gardes
ton domaine, tes mots de passe et ton volume.

Si tu avais lancé l'ancien `start.sh` dans ce volume, retire de `~/.bashrc` et
`~/.profile` le bloc entre `# >>> start.sh env >>>` et `# <<< start.sh env <<<` :
sinon les anciennes versions de Node, gh, etc. passent avant celles de l'image.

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

Tout `/config`, ton home : projets (`~/workspace`), connexions GitHub et Hugging Face,
`~/.gitconfig`, dotfiles, extensions et réglages code-server, et ce que tu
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
(`latest` ou `b13054`), `INSTALL_LLAMA=false`, `INSTALL_PI=false`
(via `--build-arg`).
