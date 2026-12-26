# Récupération d'urgence et dépannage — Mac_setup

---

## 1. Récupération d'urgence si Zsh ne démarre plus correctement

Si après un déploiement ton terminal Zsh affiche une erreur, se fige ou ne reconnaît plus tes commandes :

### Étape 1 : Ouvrir un shell propre sans charger `~/.zshrc`
Dans Terminal.app ou Ghostty (ou via `Shell -> Nouvelle commande`), lance :

```bash
/bin/zsh -f
```

(ou `/bin/bash --noprofile --norc`).

### Étape 2 : Restaurer uniquement `~/.zshrc` depuis la dernière sauvegarde

```bash
cd "/chemin/vers/Mac_setup"
bash rollback/rollback-shell.sh --only .zshrc --dry-run
bash rollback/rollback-shell.sh --only .zshrc --apply
```

### Étape 3 : Restauration manuelle directe (si le script ne peut pas tourner)

1. Liste tes sauvegardes :
   ```bash
   ls -lt ~/.mac-setup-backups/
   ```
2. Copie ton ancien `~/.zshrc` à sa place :
   ```bash
   cp -p ~/.mac-setup-backups/shell-AAAAMMJJ_HHMMSS/fichiers/.zshrc ~/.zshrc
   ```
3. Ouvre un nouvel onglet ou exécute `exec zsh`.

### Étape 4 : Récupérer un fichier écrasé lors d'une restauration
Chaque `rollback-shell.sh --apply` crée d'abord une copie de secours dans :

```text
~/.mac-setup-backups/avant-retour-AAAAMMJJ_HHMMSS-PID/
```

Tu peux y retrouver ton fichier avant restauration et comparer avec `diff -u`.

---

## 2. Guide de dépannage courant

### « Une autre opération Mac_setup est déjà en cours (code 4) »
- Vérifie si un autre terminal exécute `setup-shell.sh`, `update-shell.sh` ou `rollback-shell.sh`.
- Si le processus indiqué (PID) n'existe plus, le verrou sera nettoyé automatiquement au prochain lancement.
- Tu peux inspecter `~/.mac-setup-backups/.mac-setup.lock/owner` en lecture seule.

### « Dossier parent lié refusé : ~/.config »
- Par sécurité, Mac_setup refuse de suivre un dossier parent qui est un lien symbolique (ex. gestionnaire de dotfiles externe comme GNU Stow).
- Si tu gères déjà `~/.config` via des liens symboliques, déploie uniquement les fichiers souhaités manuellement ou utilise `--profile minimal` après avoir vérifié tes liens.

### Ghostty n'applique pas `~/.config/ghostty/config`
- Sur macOS, Ghostty donne la priorité à `~/Library/Application Support/com.mitchellh.ghostty/config` (ou `config.ghostty`) s'il existe et n'est pas vide.
- Vérifie avec `ls -la "$HOME/Library/Application Support/com.mitchellh.ghostty/"`.

### Les icônes Starship ou `eza` s'affichent comme des carrés `?`
- Vérifie que **JetBrainsMono Nerd Font** est installée et sélectionnée dans Ghostty (`font-family = "JetBrainsMono Nerd Font"`).

### « Provenance Git inattendue » lors de `update-shell.sh`
- Le dépôt dans `~/.oh-my-zsh` ou `~/.oh-my-zsh/custom/plugins/<nom>` pointe vers une autre URL distante que celle attendue dans `scripts/lib/inventaire.inc`.
- Vérifie avec `git -C <dossier> remote -v`. Si c'est un fork personnel volontaire, mets-le à jour manuellement.

### « Modifications locales détectées » sur un plugin Git
- `update-shell.sh` ignore volontairement le dépôt pour ne rien écraser.
- Inspecte avec `git -C <dossier> status`.

### Un outil personnel (NVM, Pyenv, Conda, Go, Cargo...) n'est plus trouvé
- Copie uniquement les blocs correspondants depuis ton ancien `~/.zshrc` sauvegardé (`~/.mac-setup-backups/shell-.../fichiers/.zshrc`) vers **`~/.zshrc.local`**.
- `~/.zshrc.local` est chargé automatiquement à la fin de `~/.zshrc` et n'est jamais écrasé par Mac_setup.
