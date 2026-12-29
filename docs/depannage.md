# Dépannage

## Par où commencer

Dans le terminal de la devbox, avec le port de ton app :

```bash
curl -I http://localhost:5173
```

- **Une réponse, même une erreur 404 :** l'app tourne. Le problème vient de l'adresse ou
  d'un réglage de l'app.
- **`Connection refused` :** l'app n'est pas lancée, ou pas sur ce port. Relis ce qu'elle
  affiche au démarrage.

## Dans le navigateur

| Tu vois | Pourquoi | Que faire |
|---|---|---|
| `connect ECONNREFUSED 0.0.0.0:<port>` | rien n'écoute sur ce port | lance l'app, vérifie le port |
| `Site not available` (503) | l'adresse n'est reliée à aucune devbox | vérifie l'adresse, puis [la case Coolify](#aucun-port-ne-marche) |
| La page de mot de passe | normal, une fois par navigateur | mot de passe de la devbox |
| `Blocked request. This host is not allowed` | Vite dans un conteneur | `server.allowedHosts` |
| `Invalid HTTP_HOST header` | Django | [réglage Django](lancer-une-app.md#django) |
| La page s'affiche mais ne se recharge pas | Next.js | [réglage Next.js](lancer-une-app.md#nextjs) |
| Page blanche sur `/proxy/<port>/` | ancienne façon d'ouvrir un port | utilise `https://<port>-<ta devbox>` |
| Une **autre** app s'affiche sur `localhost:<port>` | ton navigateur a gardé une ancienne page de ton ordinateur | utilise l'adresse de la devbox |
| L'app s'affiche, mais ses données manquent | son code appelle `localhost` depuis ton navigateur | [plusieurs apps à la fois](lancer-une-app.md#plusieurs-apps-à-la-fois) |

## Dans le terminal

**`required variable … is missing a value`** : il manque le `.env` du projet. Pars de
`.env.example`, ou du script du projet s'il en a un.

**`failed to connect to the docker API`** : Docker est coupé. Mets `DEVBOX_DOCKER=1` dans
Coolify, puis redémarre la devbox. S'il est déjà à 1, attends quelques secondes.

**`address already in use`** : le port est pris, souvent par une app restée ouverte dans
un autre terminal ou par un conteneur (`docker ps`). Arrête-la ou change de port.

**`VIRTUAL_ENV=/lsiopy does not match…`** : sans conséquence, `uv` utilise bien
l'environnement du projet.

**`cannot mark the expiring token as non-cacheable`** au `git push` : sans conséquence, le
jeton GitHub n'est pas mis en cache.

**Une commande veut copier dans le presse-papier** : la devbox n'y a pas accès. Ouvre le
fichier dans VS Code et copie-le de là :

```bash
code-server chemin/du/fichier
```

**Un programme s'arrête sans message** (`Killed`) : il a dépassé la mémoire. Les plafonds
se règlent dans Coolify, voir le [README](../README.md#variables-optionnelles).

## Aucun port ne marche

Si la devbox s'ouvre mais qu'aucune adresse `https://<port>-…` ne répond :

1. Dans Coolify, *Edit Compose File*, vérifie que **Escape special characters in labels**
   est décochée, enregistre, puis redéploie.
2. Dans les logs de la devbox, cherche la ligne `[devbox] ports de dev : https://…`. Si
   elle manque, l'image est trop ancienne : *Restart (pull latest)*.
3. Vérifie le DNS et le mode SSL, voir
   [Ports de dev](../README.md#ports-de-dev) dans le README.
