# Mac_setup

Assistant et scripts de configuration pour personnaliser de manière **sûre, modulaire, idempotente et réversible** un environnement shell et terminal sous macOS (**Zsh + Oh My Zsh + Starship + Ghostty + Yazi + bat**, thèmes **Catppuccin Mocha / Latte** selon l’apparence macOS).

> **Principe de sécurité fondamental** : par défaut, tous les scripts s’exécutent en mode **simulation (`--dry-run`)** et ne modifient rien. Toute modification réelle exige explicitement `--apply`.

---

## Organisation du dépôt

```text
.
├── AGENTS.md                         # Règles strictes de sécurité du dépôt
├── README.md                         # Guide principal
├── mac-setup.sh                      # Assistant interactif principal (simulation par défaut)
├── scripts/
│   ├── lib/
│   │   ├── commun.inc                # Couleurs (NO_COLOR), logs, run(), rapports, codes de sortie
│   │   ├── verrou.inc                # Verrouillage atomique contre les exécutions simultanées
│   │   ├── inventaire.inc            # Source unique (Brewfiles, dépôts Git, flavors, configs)
│   │   ├── diagnostic.inc            # Diagnostic complet (--status / --check)
│   │   ├── zsh-protection.inc        # Protection interactive de ~/.zshrc + détection d'outils
│   │   ├── homebrew.inc              # Gestion contrôlée Homebrew (4 modes)
│   │   ├── git-plugins.inc           # Installation / mise à jour Git vérifiées (--ff-only)
│   │   └── sauvegarde.inc            # Sauvegardes SHA-256, manifeste v2, compatibilité v1/v0
│   ├── formules.inc                  # Wrapper de compatibilité vers lib/inventaire.inc
│   ├── sauvegarde.inc                # Wrapper de compatibilité vers lib/sauvegarde.inc
│   ├── setup-shell.sh                # Installation et déploiement (profils + options CLI)
│   └── update-shell.sh               # Mise à jour ciblée des outils, plugins et flavors Yazi
├── config/
│   ├── Brewfile                      # CLI + Ghostty + police (source principale)
│   ├── Brewfile.ia                   # Outils IA facultatifs
│   ├── Brewfile.apps                 # Applications macOS facultatives
│   ├── plugins-lock.tsv              # Verrouillage facultatif des révisions Git (commenté par défaut)
│   ├── zshrc                         # Destination : ~/.zshrc
│   ├── starship.toml                 # Destination : ~/.config/starship.toml (mode sombre)
│   ├── starship-latte.toml           # Destination : ~/.config/starship-latte.toml (mode clair)
│   ├── ghostty-config                # Destination : ~/.config/ghostty/config
│   ├── yazi/
│   │   ├── yazi.toml                 # Destination : ~/.config/yazi/yazi.toml
│   │   ├── keymap.toml               # Destination : ~/.config/yazi/keymap.toml
│   │   └── theme.toml                # Destination : ~/.config/yazi/theme.toml
│   └── bat/
│       └── config                    # Destination : ~/.config/bat/config
├── rollback/
│   └── rollback-shell.sh             # Liste, vérification et restauration (sélective ou complète)
├── tests/
│   ├── run-tests.sh                  # Suite de tests isolés (environnement jetable uniquement)
│   └── README.md                     # Mode d'emploi des tests
├── docs/
│   ├── deepseek-review-2026-12-31.md # Revue, état des lieux et plan d'action
│   ├── securite-et-limites.md        # Sécurité, Homebrew, confiance Git et limites du rollback
│   ├── recuperation-urgence.md       # Récupération d'urgence Zsh et guide de dépannage
│   ├── validation-mac-jetable.md     # Validation sur Mac jetable, tableau des tests et suivi
│   └── archive/                      # Documents historiques non maintenus
└── .github/
    └── workflows/
        └── ci-macos.yml              # Workflow GitHub Actions sur runner macOS temporaire
```

---

## Prérequis et versions macOS visées

- **Système visé** : macOS 13 (Ventura), 14 (Sonoma), 15 (Sequoia) et versions ultérieures, sur **Apple Silicon (`arm64`)** comme **Intel (`x86_64`)**.
- **Shell d'exécution des scripts** : compatible nativement avec **Bash 3.2** fourni par macOS (aucun Bash 4+ requis).
- **Dépendances** (selon le profil choisi) :
  - **Homebrew** déjà installé (`https://brew.sh`) pour l'installation/mise à jour des formules et casks.
  - **Git** déjà installé (`xcode-select --install`) pour Oh My Zsh et les plugins Zsh.
  - **Ghostty** et **JetBrainsMono Nerd Font** (installables via le profil `dev` ou `brew bundle --file=config/Brewfile`).

---

## Préparer un Mac vierge ou une VM

Depuis la racine du projet, lance `bash mac-setup.sh` et choisis **15** pour simuler la préparation. Aucun installateur n’est téléchargé en simulation.

Pour installer les prérequis sur le Mac cible, lance `bash mac-setup.sh --apply` avec un compte utilisateur normal disposant des droits d’administration, puis choisis **15**. Une connexion Internet est nécessaire.

1. Si les outils Apple manquent, confirme le lancement de [l’installateur Apple](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools). Termine l’installation dans la fenêtre macOS, puis réponds **o** dans le terminal pour revérifier les outils et Git.
2. Si Homebrew manque, confirme son installation. L’assistant télécharge [l’installateur officiel épinglé](https://github.com/Homebrew/install/blob/1df8e3f87f3a84ebc3ec2ebde1e17fcd44909b68/install.sh) dans un dossier temporaire privé et vérifie son empreinte SHA-256 avant exécution. Homebrew peut demander une confirmation supplémentaire et un mot de passe administrateur. L’empreinte couvre le script initial uniquement.
3. Après validation, quitte le mode application avec **0**. Relance `bash mac-setup.sh` et utilise **1** pour le diagnostic, puis **3** pour simuler le profil Terminal.

Le choix 15 ne déploie aucun profil. Il conserve les prérequis déjà fonctionnels et s’arrête si une installation existante paraît incomplète. Les répertoires Homebrew habituels sont détectés hors du PATH pour la durée de l’exécution. Suis les instructions finales de Homebrew pour tes futurs terminaux.

La restauration du projet conserve les outils Apple et Homebrew. Pour retirer ces composants, consulte les procédures [Apple](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools) et [Homebrew](https://docs.brew.sh/FAQ#how-do-i-uninstall-homebrew). Vérifie aussi les [versions prises en charge par Homebrew](https://docs.brew.sh/Installation#macos-requirements) avant de préparer un ancien Mac.

Si un prérequis logiciel manque, la simulation d’installation affiche le plan et termine avec le **code 3**. Sans Homebrew fonctionnel, la liste des paquets reste indicative. Les contrôles de sécurité restent bloquants. Le diagnostic, la maintenance et l’application exigent les prérequis de leur sélection. Le profil `minimal` permet de ne traiter que les configurations.

## Guide de démarrage rapide

### Option A — Assistant interactif (recommandé)

```bash
# 1. Lancer l'assistant en mode SIMULATION (défaut, aucune modification)
bash mac-setup.sh

# 2. Ou lancer directement le diagnostic complet (lecture seule)
bash mac-setup.sh --status

# 3. Une fois satisfait de la simulation, lancer en mode APPLICATION
bash mac-setup.sh --apply
```

### Option B — Scripts individuels en ligne de commande

```bash
# 1. Diagnostic complet (lecture seule)
bash scripts/setup-shell.sh --status

# 2. Simulation du profil par défaut (terminal)
bash scripts/setup-shell.sh

# 3. Application réelle après relecture de la simulation
bash scripts/setup-shell.sh --profile terminal --apply

# 4. Optionnel : activer un journal persistant protégé (uniquement avec --apply)
bash scripts/setup-shell.sh --profile terminal --apply --log
```

Une fois terminé, ouvre une nouvelle fenêtre Ghostty (ou exécute `exec zsh`).

---

## Profils disponibles

| Profil | Contenu |
| --- | --- |
| `minimal` | Déploiement des fichiers de configuration uniquement (sans Homebrew ni Git) |
| `terminal` *(défaut)* | 16 formules CLI (`config/Brewfile`) + Oh My Zsh + 5 plugins Zsh + flavors Yazi + configurations |
| `dev` | Profil `terminal` + casks de base (`ghostty`, `font-jetbrains-mono-nerd-font`) |
| `ia` | Outils IA facultatifs uniquement (`config/Brewfile.ia`) |
| `apps` | Applications personnelles facultatives uniquement (`config/Brewfile.apps`) |
| `complet` | `dev` + `ia` + `apps` (tous les composants) |
| `personnalise` | Sélection interactive composant par composant |

Le choix 7 affiche les casks de chaque groupe avant la confirmation en mode application. Sur un Mac déjà configuré, privilégier les profils séparés avec `--brew-mode selection`. En ligne de commande, `--profile complet --apply` inclut directement les trois groupes.

Le diagnostic contrôle les dossiers parents des destinations sélectionnées avant l’installation. Un lien symbolique intermédiaire ou un fichier à la place d’un dossier bloque l’opération. Pour les applications connues, le diagnostic compare les casks installés et les noms de fichiers `.app` dans `/Applications` et `~/Applications`. Une application détectée hors Homebrew est conservée par défaut. Seule une confirmation individuelle en mode interactif permet de tenter son installation. Les applications renommées ou installées ailleurs peuvent échapper à ce contrôle.

### Stratégies Homebrew (`--brew-mode`)

- `manquants` *(défaut)* : installe uniquement les logiciels absents du groupe sélectionné (avec `HOMEBREW_NO_AUTO_UPDATE=1`).
- `maj` : met à jour uniquement les logiciels du projet déjà installés et obsolètes (jamais l'ensemble du Mac).
- `selection` : demande confirmation individuellement pour chaque logiciel manquant.
- `ignorer` : n'exécute aucune action Homebrew.

---

## Liste complète des logiciels et plugins

### Formules CLI (`config/Brewfile`)

| Logiciel | Usage |
| --- | --- |
| `starship` | Invite de commande rapide avec contexte Git et palette Catppuccin |
| `zoxide` | Navigation rapide entre dossiers fréquents (`z <dossier>`) |
| `fzf` | Recherche floue dans l'historique (`Ctrl+R`) et les fichiers (`Ctrl+T`) |
| `fd` | Remplaçant rapide de `find`, branché sur `fzf` |
| `eza` | Remplaçant moderne de `ls` avec icônes et statut Git (`ls`, `ll`, `la`, `lt`) |
| `bat` | Remplaçant de `cat` avec coloration syntaxique |
| `ripgrep` (`rg`) | Recherche de texte rapide |
| `git-delta` (`delta`) | Pager colorisé pour `git diff` / `git log` (via `GIT_PAGER`) |
| `lazygit` (`lg`) | Interface visuelle terminal pour Git |
| `tlrc` (`tldr`) | Fiches d'exemples courts pour les commandes CLI |
| `yazi` (`y`) | Gestionnaire de fichiers terminal avec changement de dossier via `y` |
| `jq`, `poppler`, `sevenzip`, `ffmpeg`, `imagemagick` | Aperçus avancés dans Yazi (JSON, PDF, archives, vidéos, images) |

### Casks de base (`config/Brewfile`)

- `ghostty` : émulateur de terminal GPU natif macOS.
- `font-jetbrains-mono-nerd-font` : police avec icônes Nerd Font pour Starship et `eza`.

### Groupes facultatifs

- **[`config/Brewfile.ia`](config/Brewfile.ia)** : `antigravity-cli`, `claude-code`, `codex`.
- **[`config/Brewfile.apps`](config/Brewfile.apps)** : `caskhub`, `droppy`, `fluidvoice`, `helium-browser`, `homebrew-app`, `peel`, `puremac`, `thaw`, `vorssaint`.

Application manuelle directe via Homebrew Bundle si souhaité :

```bash
brew bundle check --file=config/Brewfile --verbose
brew bundle --file=config/Brewfile --no-upgrade
```

### Plugins Zsh et thèmes Yazi

| Composant | Source officielle | Destination | Rôle |
| --- | --- | --- | --- |
| Oh My Zsh | `https://github.com/ohmyzsh/ohmyzsh.git` | `~/.oh-my-zsh` | Cadre Zsh (`git`, `macos`, `extract`, `sudo`) |
| `fzf-tab` | `https://github.com/Aloxaf/fzf-tab.git` | `~/.oh-my-zsh/custom/plugins/fzf-tab` | Complétion `Tab` interactive avec `fzf` et aperçu `eza` |
| `zsh-completions` | `https://github.com/zsh-users/zsh-completions.git` | `~/.oh-my-zsh/custom/plugins/zsh-completions` | Définitions de complétion supplémentaires |
| `zsh-autosuggestions` | `https://github.com/zsh-users/zsh-autosuggestions.git` | `~/.oh-my-zsh/custom/plugins/zsh-autosuggestions` | Suggestions depuis l'historique |
| `zsh-syntax-highlighting` | `https://github.com/zsh-users/zsh-syntax-highlighting.git` | `~/.oh-my-zsh/custom/plugins/zsh-syntax-highlighting` | Coloration syntaxique en temps réel |
| `zsh-history-substring-search` | `https://github.com/zsh-users/zsh-history-substring-search.git` | `~/.oh-my-zsh/custom/plugins/zsh-history-substring-search` | Recherche dans l'historique avec `↑` / `↓` |
| Flavors Yazi | `ya pkg add yazi-rs/flavors:catppuccin-{mocha,latte}` | `~/.config/yazi/flavors/` | Thèmes Catppuccin sombre et clair |

---

## Destinations des fichiers de configuration

| Fichier dans le dépôt | Destination sur le Mac | Contenu |
| --- | --- | --- |
| [`config/zshrc`](config/zshrc) | `~/.zshrc` | Homebrew (Apple Silicon/Intel), Oh My Zsh, plugins, détection clair/sombre, alias, `delta`, `fzf`+`fd`, `yazi`, `zoxide`, Starship, hook `~/.zshrc.local` |
| [`config/starship.toml`](config/starship.toml) | `~/.config/starship.toml` | Prompt Starship Catppuccin Mocha (mode sombre) |
| [`config/starship-latte.toml`](config/starship-latte.toml) | `~/.config/starship-latte.toml` | Prompt Starship Catppuccin Latte (mode clair) |
| [`config/ghostty-config`](config/ghostty-config) | `~/.config/ghostty/config` | Configuration Ghostty (`dark:Catppuccin Mocha,light:Catppuccin Latte`, divisions et raccourcis) |
| [`config/yazi/yazi.toml`](config/yazi/yazi.toml) | `~/.config/yazi/yazi.toml` | Comportement et aperçus Yazi |
| [`config/yazi/keymap.toml`](config/yazi/keymap.toml) | `~/.config/yazi/keymap.toml` | Raccourcis macOS (`Ctrl+P` Quick Look, `Ctrl+F` Finder, `Ctrl+G` lazygit) |
| [`config/yazi/theme.toml`](config/yazi/theme.toml) | `~/.config/yazi/theme.toml` | Sélection automatique Mocha / Latte |
| [`config/bat/config`](config/bat/config) | `~/.config/bat/config` | Thème `ansi`, numéros de ligne, marqueurs Git |

### Vérifier le thème dans Ghostty

Ghostty définit le fond et les couleurs du terminal. Starship dessine l’invite de commande. Zsh sélectionne la palette Mocha ou Latte au démarrage de chaque session.

Sur une VM déjà configurée, lance `bash scripts/setup-shell.sh --profile minimal --dry-run` pour vérifier les fichiers qui changeraient. Ce profil couvre toutes les configurations du projet. Après relecture, remplace `--dry-run` par `--apply` sur la VM. Quitte et rouvre Ghostty, puis compare l’invite dans `~/Downloads` et dans un dépôt Git. Après un changement d’apparence macOS, ouvre une nouvelle session Zsh pour actualiser la palette de Starship.

### Préserver tes réglages personnels (`~/.zshrc.local`)

- Si un `~/.zshrc` personnalisé est détecté, `setup-shell.sh` **détecte automatiquement** les références à NVM, Node.js, Python, Pyenv, Conda, Homebrew, SDKMAN, Android SDK, Cargo, Go et `PATH` sans exécuter le fichier, puis propose : **1. Conserver (défaut)**, **2. Comparer (secrets masqués)**, **3. Sauvegarder et remplacer**, **4. Annuler**.
- **`~/.zshrc.local`** n'est jamais écrasé et est sourcé automatiquement en fin de `~/.zshrc`.

### Note sur Ghostty sous macOS

Ghostty lit `~/.config/ghostty/config`, mais donne la priorité à `~/Library/Application Support/com.mitchellh.ghostty/config` s'il existe. Le diagnostic te préviendra automatiquement s'il détecte ce fichier.

---

### Terminal interactif

Quand `bat` est disponible, `cat` utilise `bat --paging=never` avec le style configuré. Pour lire un fichier sans mise en forme, utiliser `/bin/cat`. Si `fzf --zsh` échoue, le shell continue sans charger ses raccourcis.

### Sauvegardes et permissions

Les installations commencent dans `~/.mac-setup-backups/session-*` quand elles incluent Homebrew, Git ou les thèmes Yazi. Dès la première configuration à sauvegarder, le dossier devient une sauvegarde `shell-*`. Une session interrompue avant cette étape figure dans `--list` sans bloquer la restauration. Une sauvegarde `shell-*` incomplète bloque toujours la sélection automatique. Le retour arrière concerne les configurations et ne désinstalle aucun logiciel.

Lors du remplacement de `~/.zshrc`, la copie temporaire est protégée en mode `600` avant le renommage. Un fichier conservé ou déjà identique garde ses droits. La restauration récupère le mode initial.

## Commandes de maintenance et de sauvegarde

Par défaut, la maintenance Homebrew vise les formules CLI. Le choix 9 propose aussi Ghostty et JetBrains Mono Nerd Font. Les options `--include-core-casks`, `--include-ia` et `--include-apps` sont cumulables et ne mettent à jour que les paquets déjà gérés par Homebrew.

```bash
# Vérifier les mises à jour disponibles (simulation)
bash scripts/update-shell.sh --check

# Simuler aussi les mises à jour de Ghostty et de la police
bash scripts/update-shell.sh --check --include-core-casks

# Appliquer les mises à jour (outils du projet, Oh My Zsh, plugins vérifiés, Yazi)
bash scripts/update-shell.sh --apply

# Créer une sauvegarde sans remplacer les configurations
bash scripts/setup-shell.sh --backup-only --apply

# Lister les sauvegardes disponibles
bash rollback/rollback-shell.sh --list

# Vérifier l'intégrité d'une sauvegarde (lecture seule)
bash rollback/rollback-shell.sh --verify

# Simuler une restauration complète ou sélective
bash rollback/rollback-shell.sh
bash rollback/rollback-shell.sh --only .zshrc

# Appliquer la restauration
bash rollback/rollback-shell.sh --apply
```

---

## Documentation complémentaire

- [`docs/deepseek-review-2026-12-31.md`](docs/deepseek-review-2026-12-31.md) — Revue du 31 décembre 2026 : état des lieux, vérifications et plan d'action priorisé (R1 à R12).
- [`docs/securite-et-limites.md`](docs/securite-et-limites.md) — Mécanismes de sécurité, verrouillage, provenance Git, effets indirects Homebrew et limites du retour arrière.
- [`docs/recuperation-urgence.md`](docs/recuperation-urgence.md) — Procédure de récupération d'urgence si Zsh ne démarre plus et guide de dépannage.
- [`docs/validation-mac-jetable.md`](docs/validation-mac-jetable.md) — Procédure de validation sur Mac jetable, tableau des tests et suivi des validations.
- [`docs/archive/`](docs/archive/README.md) — Documents historiques non maintenus (état du projet, prochaines étapes, revue de la PR #1, audit de fiabilité du 27 décembre 2026).
