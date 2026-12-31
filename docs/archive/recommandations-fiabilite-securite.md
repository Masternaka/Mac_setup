# Recommandations de fiabilité et de sécurité avant utilisation sur le Mac principal

> **Document historique — archivé le 31 décembre 2026.**
> Ce document n'est plus maintenu et son contenu peut être obsolète. Ses points sont repris et complétés dans [`deepseek-review-2026-12-31.md`](../deepseek-review-2026-12-31.md) (R3 à R9 et R12). Voir aussi le [README](../../README.md).

Ce document recense les améliorations recommandées après audit du dépôt **Mac_setup** pour rendre le déploiement plus fiable et plus sûr sur un Mac personnel déjà configuré (au-delà des essais en VM vierge).

La base actuelle est déjà solide : mode simulation (`--dry-run`) par défaut, verrouillage atomique contre les exécutions simultanées, sauvegardes versionnées v2 avec empreintes SHA-256, protection interactive de `~/.zshrc`, aucun `sudo` ni `curl | bash`.

---

## 1. Priorité haute — Prévenir les blocages sur un Mac déjà configuré

### 1.1 Vérifier tous les sous-dossiers parents dès le diagnostic
- **Fichiers concernés :** [`scripts/lib/diagnostic.inc`](../../scripts/lib/diagnostic.inc), [`scripts/lib/sauvegarde.inc`](../../scripts/lib/sauvegarde.inc)
- **Constat :** Le diagnostic contrôle uniquement si `~/.config` est un lien symbolique. Les sous-dossiers intermédiaires (`~/.config/ghostty`, `~/.config/yazi`, `~/.config/bat`, `~/.oh-my-zsh`, `~/.oh-my-zsh/custom`, `~/.oh-my-zsh/custom/plugins`) ne sont contrôlés qu'à l'étape 4 via `verifier_parents`.
- **Risque :** Le diagnostic peut passer sans erreur critique, `setup-shell.sh --apply` installe tous les paquets Homebrew et dépôts Git, puis échoue brutalement au déploiement des fichiers de configuration.
- **Amélioration recommandée :** Vérifier l'intégralité de la chaîne parente de chaque destination de `CONFIG_FILES_INVENTAIRE` et des dépôts Git dès `executer_diagnostic_complet`.

### 1.2 Éviter qu'une interruption bloque la sélection automatique du retour arrière
- **Fichiers concernés :** [`scripts/setup-shell.sh`](../../scripts/setup-shell.sh), [`rollback/rollback-shell.sh`](../../rollback/rollback-shell.sh)
- **Constat :** `ensure_backup_dir` crée `shell-AAAAMMJJ_HHMMSS/manifest.tsv` (sans sceau `manifest.sha256`) **avant** `etape_homebrew`, alors que le sceau n'est écrit qu'à la fin du script.
- **Risque :** En cas de `Ctrl+C`, de coupure réseau pendant `brew install`, ou d'arrêt anticipé avant le déploiement, le dernier dossier `shell-*` reste incomplet en tête de pile et bloque ensuite `rollback-shell.sh` sans `--backup`.
- **Amélioration recommandée :** Ne créer `manifest.tsv` qu'au moment de l'étape 4 (configurations), en séparant les métadonnées de session (`etat-initial.txt` / `ajouts-session.tsv`), ou enregistrer un état d'interruption explicite dans le `trap`.

### 1.3 Détecter les applications déjà installées hors Homebrew
- **Fichiers concernés :** [`scripts/lib/homebrew.inc`](../../scripts/lib/homebrew.inc), [`scripts/lib/diagnostic.inc`](../../scripts/lib/diagnostic.inc)
- **Constat :** `traiter_brewfile` ne consulte que `brew list --cask -1`.
- **Risque :** Sur un Mac déjà utilisé, une application installée manuellement dans `/Applications` ou `~/Applications` (ex. Ghostty ou une application de `Brewfile.apps`) n'est pas connue de Homebrew : `brew install --cask` échoue avec un conflit de dossier existant, et certains casks `.pkg` peuvent demander un mot de passe administrateur.
- **Amélioration recommandée :** Signaler au diagnostic les applications déjà présentes dans `/Applications` ou `~/Applications`, et éviter le profil `complet` tout-en-un sur le Mac principal.

---

## 2. Priorité moyenne — Sécurité du shell et chaîne de confiance

### 2.1 Figer les révisions des dépôts Git (protection *supply-chain*)
- **Fichier concerné :** [`config/plugins-lock.tsv`](../../config/plugins-lock.tsv)
- **Constat :** Toutes les entrées sont commentées par défaut. Oh My Zsh et les 5 plugins Zsh suivent donc la tête de branche `master` sur GitHub, et leur code est chargé à chaque ouverture de Zsh.
- **Amélioration recommandée :** Une fois validés sur la VM, relever les 6 empreintes SHA-1 vérifiées et les inscrire dans `config/plugins-lock.tsv` :
  ```bash
  git -C ~/.oh-my-zsh rev-parse HEAD
  git -C ~/.oh-my-zsh/custom/plugins/<nom> rev-parse HEAD
  ```

### 2.2 Rendre `config/zshrc` tolérant aux versions déjà installées et aux alias
- **Fichiers concernés :** [`config/zshrc`](../../config/zshrc), [`config/bat/config`](../../config/bat/config)
- **`fzf --zsh` (ligne 116) :** Si une version de `fzf < 0.48` est déjà présente sur le Mac (et conservée en mode `--brew-mode manquants`), `source <(fzf --zsh)` affiche une erreur à chaque ouverture de terminal.
  - *Amélioration :* encapsuler l'initialisation avec un garde-fou silencieux :
    ```zsh
    if fzf_init="$(fzf --zsh 2>/dev/null)"; then
      eval "$fzf_init"
    fi
    ```
- **`alias cat="bat --paging=never"` (ligne 69) :** Combiné à `--style="numbers,changes,header"` dans `config/bat/config`, l'alias `cat` affiche des numéros de lignes et des bordures qui compliquent le copier-coller depuis le terminal.
  - *Amélioration :* utiliser `alias cat="bat --paging=never --plain"` ou conserver `cat` natif et appeler `bat` explicitement.

### 2.3 Préserver des permissions restrictives (`600`) sur `~/.zshrc`
- **Fichier concerné :** [`scripts/lib/sauvegarde.inc`](../../scripts/lib/sauvegarde.inc)
- **Constat :** `copier_et_verifier` utilise `cp -pRP`, qui applique les permissions du dépôt Git (généralement `644`).
- **Risque :** Si un `~/.zshrc` existant avait des permissions `600`, le fichier déployé devient lisible par les autres comptes locaux du Mac.
- **Amélioration recommandée :** Forcer `chmod 600` sur `~/.zshrc` lors du déploiement (ou conserver `600` si le fichier d'origine était en `600`).

---

## 3. Priorité faible — Maintenance, casks et validation continue (CI)

### 3.1 Déclencher la CI sur les pushs vers `main`
- **Fichier concerné :** [`.github/workflows/ci-macos.yml`](../../.github/workflows/ci-macos.yml)
- **Constat :** Le workflow ne s'exécute que sur `pull_request` et `workflow_dispatch`. Les pushs directs sur `main` ne lancent pas automatiquement ShellCheck ni la suite de tests (dont le libellé affiche encore `36 cas` au lieu de `37 cas`).
- **Amélioration recommandée :** Ajouter un déclencheur `push` sur la branche `main` et actualiser le libellé de la suite de tests.
- **Rappel dépôt local :** Ne pas oublier de commiter/pousser la modification locale restante dans `config/zshrc` (correctif `eza --icons=auto`) avant d'utiliser le dépôt sur le Mac cible.

### 3.2 Clarifier la mise à jour des casks et le périmètre du profil `complet`
- **Fichiers concernés :** [`scripts/update-shell.sh`](../../scripts/update-shell.sh), [`mac-setup.sh`](../../mac-setup.sh), [`config/Brewfile.apps`](../../config/Brewfile.apps)
- **Constat :** `update-shell.sh` ne met pas à jour les casks de `config/Brewfile` (`ghostty`, `font-jetbrains-mono-nerd-font`), et le choix 9 du menu ne propose pas `--include-ia` ni `--include-apps`. Par ailleurs, le choix 7 (`complet`) installe d'un bloc les applications tierces de `config/Brewfile.apps`.
- **Amélioration recommandée :**
  - Proposer explicitement la mise à jour des casks dans le menu de maintenance si souhaité.
  - Confirmer ou isoler `config/Brewfile.apps` en dehors d'une installation automatique complète sur un Mac principal.

---

## 4. Protocole prudent pour l'application sur le Mac principal

1. **Sauvegarder avant toute action :**
   - Réaliser un instantané Time Machine (ou sauvegarde système habituelle).
   - Créer une sauvegarde de l'état actuel des configurations :
     ```bash
     bash scripts/setup-shell.sh --backup-only --apply
     ```
   - Garder un terminal de secours ouvert avec un shell vierge (`/bin/zsh -f`).
2. **Analyser en lecture seule :**
   ```bash
   bash mac-setup.sh --status
   bash mac-setup.sh
   ```
   Relire les conflits signalés (notamment les outils détectés dans `~/.zshrc` : NVM, Pyenv, Conda, Go, Cargo, `PATH`, etc.).
3. **Déployer progressivement avec journalisation (`--log`) :**
   - Commencer par le profil `terminal`, puis `dev`.
   - Installer `ia` et `apps` séparément avec le mode Homebrew **sélection individuelle** (`--brew-mode selection`) plutôt que via le profil `complet`.
4. **Protéger `~/.zshrc` :**
   - Choisir **Conserver** au premier essai, ou migrer les blocs personnels vers `~/.zshrc.local` (jamais écrasé) après vérification de la sauvegarde.
5. **Vérifier l'intégrité du retour arrière avant de fermer le terminal de secours :**
   ```bash
   bash rollback/rollback-shell.sh --verify
   ```
   En cas de problème au démarrage de Zsh, suivre [`docs/recuperation-urgence.md`](../recuperation-urgence.md).
