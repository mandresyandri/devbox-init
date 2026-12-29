# Lancer une app dans la devbox

**La règle :** lance ton app dans le terminal, puis ouvre son port **devant** l'adresse
de ta devbox.

```
https://<port>-<ta devbox>
```

Si ta devbox est `devbox.exemple.fr` et ton app écoute sur 5173, ouvre
`https://5173-devbox.exemple.fr`. Le mot de passe est celui de la devbox, demandé une
fois pour tous les ports.

Il n'y a rien d'autre à lancer : ni tunnel, ni port à ouvrir sur le serveur.

> `devbox.exemple.fr/5173` ne marche pas : le port se met devant, avec un tiret.

## Récupérer un projet

```bash
cd /config/workspace
gh repo clone mon-compte/mon-projet
cd mon-projet
```

Un dossier par projet. Ne lance pas `git init` dans `workspace` lui-même : tous tes
projets se retrouveraient dans le même dépôt.

Si le projet a un `.env.example`, crée ton `.env` : il n'est jamais sur GitHub.

```bash
cp .env.example .env
```

## Sans Docker

C'est le plus simple, et ça suffit pour la plupart des projets.

| Projet | Commande | Port | Réglage |
|---|---|---|---|
| Vite (React, Vue, Svelte…) | `npm install && npm run dev` | 5173 | aucun |
| Next.js | `npm install && npm run dev` | 3000 | [une ligne](#nextjs) |
| FastAPI | `uv run fastapi dev` | 8000 | aucun |
| Django | `uv run python manage.py runserver` | 8000 | [deux lignes](#django) |
| Streamlit | `uv run streamlit run app.py` | 8501 | aucun |
| Projet uv avec sa propre commande | `uv sync`, puis la commande du projet | voir son README | aucun |
| Fichiers HTML | `python -m http.server 8080` | 8080 | aucun |

Laisse `127.0.0.1` ou `localhost` comme adresse d'écoute : pas besoin de `--host 0.0.0.0`.

**Python :** si le projet demande une autre version que celle de la devbox, `uv` la
télécharge tout seul.

### Next.js

Sans ce réglage, la page s'affiche mais ne se recharge pas quand tu modifies le code.
Dans `next.config.js`, puis relance :

```js
module.exports = {
  allowedDevOrigins: ['*.exemple.fr'],
}
```

### Django

Sans ce réglage, Django répond `Invalid HTTP_HOST header`. Dans `settings.py` :

```python
ALLOWED_HOSTS = ["localhost", "127.0.0.1", ".exemple.fr"]
CSRF_TRUSTED_ORIGINS = ["https://*.exemple.fr"]
```

La deuxième ligne sert aux formulaires, connexion à l'admin comprise. Garde ces valeurs
pour le développement.

## Avec Docker

À activer une fois par devbox : `DEVBOX_DOCKER=1` dans *Environment Variables* de
Coolify, puis redémarre. Ensuite :

```bash
docker compose up -d
```

Le port à ouvrir est **celui de gauche** dans `ports:` :

```yaml
ports:
  - "8080:80"             # https://8080-devbox.exemple.fr
  - "127.0.0.1:3000:3000" # https://3000-devbox.exemple.fr, marche aussi
```

- Un service sans `ports:` reste interne. C'est normal pour une base de données ou une API
  placée derrière un frontend.
- Le port est prêt 2 à 3 secondes après le démarrage du conteneur.
- `docker compose ps` montre l'état, `docker compose logs -f` les messages, et
  `docker compose down` arrête tout en gardant les données.
- Vite lancé **dans** un conteneur a besoin de `server: { allowedHosts: ['.exemple.fr'] }`
  dans `vite.config.js`.

## Plusieurs apps à la fois

Donne un port différent à chacune, dans un terminal chacune :

```bash
npm run dev -- --port 5174
```

Dans la devbox, elles se parlent par `localhost`. Mais du code qui tourne dans **ton
navigateur** ne peut pas appeler `localhost:8000` : `localhost`, c'est alors ton
ordinateur. Fais passer l'API par le serveur du frontend, ce qui évite aussi les erreurs
CORS. Avec Vite :

```js
// vite.config.js
export default {
  server: { proxy: { '/api': 'http://localhost:8000' } },
}
```

## Bases de données

Une base n'est pas un site : elle ne s'ouvre pas dans le navigateur. Avec
`ports: ["5432:5432"]`, elle répond sur `localhost:5432` dans la devbox, pour ton code
comme pour une extension VS Code.

## Garder une app allumée

Une app lancée dans le terminal peut s'arrêter après une longue déconnexion. Pour la
garder :

```bash
tmux new -s app
```

Lance ton app, puis `Ctrl-B` et `D` pour sortir sans l'arrêter. `tmux attach -t app` pour
y revenir.

Redémarrer la devbox arrête tout ce qui tourne dans les terminaux. Les conteneurs
Docker, eux, repartent seuls s'ils ont `restart: unless-stopped`.

## Ce qui ne passe pas

- **Webhooks, apps mobiles, partage à quelqu'un d'autre :** le mot de passe les bloque.
  Pour ça, déploie l'app dans Coolify avec son propre domaine.
- **Port 8443 :** déjà pris par VS Code.
- **Serveur de dev en HTTPS :** lance-le en HTTP. L'adresse publique est déjà en HTTPS.
- **Docker sur `127.0.0.1` avec un port au-dessus de 25535 :** pas relayé.

Un souci ? Voir [depannage.md](depannage.md).
