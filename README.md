# Mac_setup

Scripts et fichiers de configuration pour personnaliser un environnement shell et terminal sous macOS (**Zsh + Oh My Zsh + Starship + Ghostty**, thèmes **Catppuccin Mocha / Latte** selon l’apparence macOS).

## Organisation du dépôt

```text
.
├── AGENTS.md
├── README.md
├── scripts/
│   └── setup-shell.sh        # Installation et déploiement (simulation par défaut)
├── config/
│   ├── zshrc                 # Destination : ~/.zshrc
│   ├── starship.toml         # Destination : ~/.config/starship.toml (mode sombre)
│   ├── starship-latte.toml   # Destination : ~/.config/starship-latte.toml (mode clair)
│   └── ghostty-config        # Destination : ~/.config/ghostty/config
└── rollback/
    └── rollback-shell.sh     # Restauration de la sauvegarde (simulation par défaut)
```

## Prérequis

Sur le Mac cible (Apple Silicon ou Intel, macOS avec Bash 3.2 ou plus récent) :

- **Homebrew** et **Git** déjà installés (`https://brew.sh`, `xcode-select --install`)
- **Ghostty** déjà installé
- **JetBrainsMono Nerd Font** déjà installée (pour le rendu des icônes Starship et `eza`)

## Outils et plugins installés

Avec `--apply`, le script [`scripts/setup-shell.sh`](scripts/setup-shell.sh) installe uniquement ce qui manque :

| Outil / Plugin | Source | Usage |
| --- | --- | --- |
| `starship` | Homebrew | Invite de commande rapide avec contexte Git et palette Catppuccin Mocha |
| `zoxide` | Homebrew | Navigation rapide entre dossiers fréquents (`z <dossier>`) |
| `fzf` | Homebrew | Recherche floue dans l’historique (`Ctrl+R`) et les fichiers (`Ctrl+T`) |
| `fd` | Homebrew | Remplaçant rapide de `find`, branché sur `fzf` (`Ctrl+T` / `Alt+C`) |
| `eza` | Homebrew | Remplaçant moderne de `ls` avec icônes et statut Git (`ls`, `ll`, `la`, `lt`) |
| `bat` | Homebrew | Remplaçant de `cat` avec coloration syntaxique |
| `ripgrep` (`rg`) | Homebrew | Recherche de texte ultra rapide |
| `git-delta` (`delta`) | Homebrew | Pager colorisé pour `git diff` / `git log` (activé via `GIT_PAGER`) |
| `lazygit` (`lg`) | Homebrew | Interface visuelle dans le terminal pour Git |
| `tlrc` (`tldr`) | Homebrew | Fiches d’exemples courts pour les commandes CLI |
| `yazi` (`y`) | Homebrew | Gestionnaire de fichiers terminal avec changement de dossier via `y` |
| Oh My Zsh | Git (`~/.oh-my-zsh`) | Gestion de Zsh et des plugins (`git`, `macos`, `extract`, `sudo`) |
| `fzf-tab` | Git (`~/.oh-my-zsh/custom/plugins/`) | Menu de complétion `Tab` interactif avec `fzf` et aperçu `eza` |
| `zsh-completions` | Git (`~/.oh-my-zsh/custom/plugins/`) | Définitions de complétion supplémentaires |
| `zsh-autosuggestions` | Git (`~/.oh-my-zsh/custom/plugins/`) | Suggestions à partir de l’historique |
| `zsh-syntax-highlighting` | Git (`~/.oh-my-zsh/custom/plugins/`) | Coloration syntaxique des commandes en temps réel |
| `zsh-history-substring-search` | Git (`~/.oh-my-zsh/custom/plugins/`) | Recherche dans l’historique avec les flèches `↑` / `↓` |

## Fichiers de configuration livrables

| Fichier dans le dépôt | Destination sur le Mac | Contenu |
| --- | --- | --- |
| [`config/zshrc`](config/zshrc) | `~/.zshrc` | Garde Homebrew sans doublon, Oh My Zsh, tous les plugins, détection clair/sombre macOS, alias `eza`/`bat`/`lg`, `delta`, `fzf`+`fd`, `yazi` (`y`), `zoxide`, Starship, hook `~/.zshrc.local` |
| [`config/starship.toml`](config/starship.toml) | `~/.config/starship.toml` | Prompt Starship avec palette officielle Catppuccin Mocha (mode sombre) |
| [`config/starship-latte.toml`](config/starship-latte.toml) | `~/.config/starship-latte.toml` | Prompt Starship avec palette officielle Catppuccin Latte (mode clair) |
| [`config/ghostty-config`](config/ghostty-config) | `~/.config/ghostty/config` | Ta configuration Ghostty améliorée (`dark:Catppuccin Mocha,light:Catppuccin Latte`, 10 Mo de scrollback, compatibilité SSH, transparence, flou macOS, splits et raccourcis) |

## Mode d’emploi

### 1. Diagnostic (lecture seule)

Pour vérifier quels outils, plugins et fichiers sont déjà présents :

```bash
bash scripts/setup-shell.sh --status
```

### 2. Simulation (comportement par défaut)

Sans option (ou avec `--dry-run`), le script affiche exactement ce qu’il ferait sans rien modifier :

```bash
bash scripts/setup-shell.sh
# ou explicitement :
bash scripts/setup-shell.sh --dry-run
```

### 3. Application réelle

Après avoir relu le bilan de simulation :

```bash
bash scripts/setup-shell.sh --apply
```

Le script sauvegarde automatiquement les fichiers existants dans un dossier horodaté `~/.mac-setup-backups/shell-YYYYMMDD_HHMMSS/` avant de copier les nouvelles configurations.

Une fois terminé, ouvre une nouvelle fenêtre Ghostty (ou lance `exec zsh`).

### 4. Préserver tes réglages personnels (`~/.zshrc.local`)

Si ton ancien `~/.zshrc` (conservé dans la sauvegarde horodatée) contenait des variables ou outils propres à ta machine (`PATH` spécifiques, `nvm`, `pyenv`, alias privés…), copie-les une seule fois dans `~/.zshrc.local`. Ce fichier est chargé automatiquement à la fin de `~/.zshrc` et n’est jamais écrasé par le script.

### Note sur Ghostty sous macOS

Ghostty lit `~/.config/ghostty/config`, mais donne la priorité à `~/Library/Application Support/com.mitchellh.ghostty/config` si ce fichier existe. Le script te préviendra s’il le détecte.

Pour vérifier les thèmes intégrés disponibles dans ta version de Ghostty :

```bash
ghostty +list-themes
```

## Retour arrière

Pour annuler le déploiement des fichiers de configuration et restaurer la dernière sauvegarde horodatée :

```bash
# 1. Simuler la restauration (défaut)
bash rollback/rollback-shell.sh

# 2. Appliquer la restauration
bash rollback/rollback-shell.sh --apply
```

Pour cibler une sauvegarde précise :

```bash
bash rollback/rollback-shell.sh --backup "$HOME/.mac-setup-backups/shell-YYYYMMDD_HHMMSS" --apply
```

Le retour arrière ne désinstalle pas automatiquement les formules Homebrew ni Oh My Zsh. Si tu souhaites aussi les retirer manuellement :

```bash
brew uninstall starship zoxide fzf eza bat ripgrep fd git-delta lazygit tlrc yazi
# Et, après vérification : supprimer le dossier ~/.oh-my-zsh
```
