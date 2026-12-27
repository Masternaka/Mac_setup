# Sécurité, sauvegardes et limites — Mac_setup

Ce document détaille les protections intégrées au projet, les comportements de Homebrew et Git, le fonctionnement des sauvegardes et les limites honnêtes du retour arrière.

---

## 1. Mécanismes de sécurité

### Mode simulation par défaut
- Sans `--apply`, `setup-shell.sh`, `update-shell.sh`, `rollback-shell.sh` et `mac-setup.sh` n'écrivent **aucun fichier**, ne créent **aucun verrou** et ne modifient **aucun réglage système**.
- Toutes les opérations modificatrices passent par `run()` (ou par un garde-fou explicite `DRY_RUN=0`).

### Verrouillage contre les exécutions simultanées (`scripts/lib/verrou.inc`)
- En mode `--apply`, un verrou atomique basé sur `mkdir -m 700` est créé dans `~/.mac-setup-backups/.mac-setup.lock`.
- Le fichier `owner` enregistre atomiquement (via fichier temporaire + `mv`) le PID, l'opération et l'horodatage.
- Si `owner` est absent ou incomplet (initialisation en cours), le second processus attend brièvement puis relit ; si le propriétaire reste inconnu, il conserve le verrou intact et s'arrête avec le code `4`.
- Si un autre processus actif détient le verrou, la nouvelle exécution s'arrête immédiatement avec le code de sortie `4`.
- Si le processus propriétaire n'existe plus (`kill -0` échoue), la reprise du verrou abandonné est sérialisée par un verrou de reprise atomique (`.mac-setup.lock.reprise`) avec revérification du PID.
- Les signaux `INT` (Ctrl+C), `TERM` et `EXIT` nettoient les fichiers temporaires et libèrent le verrou uniquement s'il appartient au PID courant.

### Protection de `~/.zshrc` (`scripts/lib/zsh-protection.inc`)
- Détecte si `~/.zshrc` est absent, lien symbolique, lien cassé, identique, géré par Mac_setup mais modifié (`MAC_SETUP_MANAGED`), ou personnalisé.
- Pour les profils déployant les configurations, la décision sur `~/.zshrc` est demandée **avant** toute installation Homebrew, Git ou Yazi ; l'empreinte du fichier est mémorisée et revérifiée avant remplacement pour bloquer toute modification concurrente.
- Analyse statiquement (sans jamais sourcer ni exécuter le fichier) la présence de NVM, Node.js, Python, Pyenv, Conda, Homebrew, SDKMAN, Android SDK, Cargo, Go et `PATH`.
- Ne fusionne **jamais** automatiquement du code Zsh arbitraire.
- Lors d'une comparaison (`diff`), masque automatiquement les valeurs ressemblant à des jetons, mots de passe ou clés API (`TOKEN`, `SECRET`, `PASSWORD`, `API_KEY`, `ghp_`, `sk-`, `AIza`, etc.).
- Le choix par défaut en mode interactif est toujours **1. Conserver la configuration actuelle**.
- `~/.zshrc.local` est toujours préservé intact.

### Contrôle statique ciblé des configurations Yazi (`scripts/lib/diagnostic.inc`)
- Lorsque les configurations sont sélectionnées, le diagnostic vérifie sans dépendre de `yazi` ni de Python que les trois sources (`config/yazi/{yazi,keymap,theme}.toml`) ne déclarent pas de clé TOML racine `"$schema"` (rejetée par Yazi au profit de la directive commentaire `#:schema <URL>`).
- Une source fautive bloque le diagnostic et le déploiement avec le chemin et le numéro de ligne ; une copie déjà installée dans `~/.config/yazi/` contenant ce défaut est signalée en avertissement sans bloquer son remplacement par la source corrigée.
- Ce contrôle reste volontairement ciblé sur ce défaut précis et ne prétend pas valider toute la compatibilité de configuration Yazi.

### Journaux persistants facultatifs
- Désactivés par défaut. Activables uniquement avec `--log` en mode `--apply`.
- Écrits dans `~/.mac-setup-backups/logs/` avec permissions `0700` (dossier) et `0600` (fichier).
- Filtrage automatique des motifs de secrets avant écriture.

---

## 2. Confiance envers les sources externes (Git & plugins)

- Aucun `curl | bash` ou script distant n'est jamais exécuté.
- Tous les dépôts (Oh My Zsh et les 5 plugins Zsh) sont centralisés dans `scripts/lib/inventaire.inc` avec leur URL HTTPS officielle, leur branche attendue et leur fichier sentinelle.
- Avant chaque mise à jour (`update-shell.sh`), le script vérifie :
  1. Que le dossier n'est pas un lien symbolique et contient `.git` + le fichier sentinelle.
  2. Que `remote.origin.url` correspond exactement à l'URL officielle attendue.
  3. Que le dépôt est propre (`git status --porcelain` vide).
  4. Que la branche courante et la branche suivie (`upstream`) correspondent à la branche attendue.
  5. Que la mise à jour est strictement en avance rapide (`git pull --ff-only`).
- **Verrouillage facultatif** : tu peux renseigner des SHA-1 vérifiés par toi dans `config/plugins-lock.tsv` pour figer les dépôts sur des commits précis.
- **Limites de confiance** : sans verrouillage par commit, cloner ou mettre à jour depuis GitHub implique de faire confiance aux mainteneurs des dépôts officiels (`ohmyzsh`, `Aloxaf`, `zsh-users`) et à GitHub au moment de l'exécution.

---

## 3. Gestion contrôlée de Homebrew et effets indirects

- Les inventaires sont séparés en trois fichiers déclaratifs sans exécution Ruby : `config/Brewfile`, `config/Brewfile.ia`, `config/Brewfile.apps`.
- Lors d'une installation ciblée, `HOMEBREW_NO_AUTO_UPDATE=1` est positionné pour éviter une mise à jour automatique implicite de Homebrew.
- `update-shell.sh` ne met jamais à jour tout le Mac : il ne cible que les paquets listés dans le projet qui sont déjà installés.
- **Effets indirects documentés par Homebrew** :
  - Installer ou mettre à jour une formule peut installer ou mettre à jour ses **dépendances partagées** (ex. bibliothèques partagées liées à `ffmpeg`, `imagemagick`, `poppler`).
  - `brew bundle` sans `--no-upgrade` peut mettre à jour des paquets existants ; c'est pourquoi les scripts utilisent `brew install` / `brew upgrade` ciblés et recommandent `brew bundle --no-upgrade` pour les installations manuelles.
  - Les logiciels déjà installés avant Mac_setup ne sont **jamais** désinstallés automatiquement.

---

## 4. Fonctionnement des sauvegardes et limites du retour arrière

### Formats de manifeste supportés
- **v2 (actuel)** : 7 colonnes (`version`, `etat`, `relatif`, `destination`, `permissions`, `avant`, `deploie`), scellé par `manifest.sha256`, accompagné de `etat-initial.txt` (version macOS, architecture, profil, formules/casks initiaux, révisions Git, flavors Yazi) et `ajouts-session.tsv`.
- **v1 (compatible)** : 5 colonnes avec `manifest.sha256`.
- **v0 (compatible avec avertissement)** : 3 colonnes sans empreinte (déclenche une confirmation `RESTAURER` obligatoire).

### Ce qui est restaurable de manière fiable
- Les 8 fichiers de configuration déployés (`~/.zshrc`, `~/.config/starship.toml`, `~/.config/starship-latte.toml`, `~/.config/ghostty/config`, `~/.config/yazi/{yazi,keymap,theme}.toml`, `~/.config/bat/config`), y compris leurs liens symboliques et les permissions des fichiers ordinaires (v2 : les écarts de permissions sont détectés et corrigés après confirmation sans réécrire un contenu identique, et le mode obtenu après `chmod` est vérifié).
- Les sessions terminées sans modification de configuration sont conservées dans l'historique avec le marqueur `session-sans-config`, signalées dans `--list` et exclues de la sélection automatique de `rollback-shell.sh`.
- Avant toute écriture de restauration, une copie de secours de l'état présent est créée dans `~/.mac-setup-backups/avant-retour-AAAAMMJJ_HHMMSS-PID/`.
- Les sauvegardes existantes ne sont jamais supprimées automatiquement.

### Ce qui n'est PAS restaurable automatiquement
- **Les versions exactes des formules/casks Homebrew** : Homebrew ne garantit pas le retour à une version antérieure exacte après un `brew upgrade` (et ses dépendances partagées ont pu évoluer). Les paquets installés par le projet sont simplement notés dans `ajouts-session.tsv` pour te permettre une désinstallation manuelle ciblée si tu le souhaites.
- **Les dépôts Git (`~/.oh-my-zsh` et plugins)** : leurs révisions initiales sont enregistrées dans `etat-initial.txt` ; le retour arrière ne supprime ni ne réécrit automatiquement ces dépôts.
- **Les flavors Yazi** : leur état initial est consigné dans `etat-initial.txt`, sans suppression automatique.

---

## 5. Codes de sortie

| Code | Signification |
| --- | --- |
| `0` | Succès complet ou simulation réussie |
| `1` | Erreur générale (intégrité, fichier manquant, échec système) |
| `2` | Erreur d'arguments ou utilisation invalide |
| `3` | Prérequis manquant ou erreur critique au diagnostic |
| `4` | Verrou d'exécution actif (une autre opération Mac_setup est en cours) |
| `5` | Opération annulée par l'utilisateur |
| `6` | Succès partiel (au moins une étape non fatale a échoué) |
| `130` | Interruption par signal (`Ctrl+C` / `SIGTERM`) |
