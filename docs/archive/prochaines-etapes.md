# Prochaines étapes — Mac_setup

> **Document historique — archivé le 31 décembre 2026.**
> Ce document n'est plus maintenu et son contenu peut être obsolète. Voir [`deepseek-review-2026-12-31.md`](../deepseek-review-2026-12-31.md) (plan d'action, R1 à R12) et [`validation-mac-jetable.md`](../validation-mac-jetable.md) (procédure de validation).

Ce guide récapitule les étapes à suivre maintenant que la PR #1 (`fix/recommandations-revue`) est validée en CI (ShellCheck vert et 36/36 tests isolés réussis sur macOS).

---

## Étape 1 : Fusionner la PR #1 dans `main`

1. Fusionner la Pull Request sur GitHub : https://github.com/Masternaka/Mac_setup/pull/1 (avec suppression de la branche `fix/recommandations-revue`).
2. Mettre à jour le dépôt local sur `main` :
   ```bash
   git checkout main
   git pull --ff-only origin main
   git branch -d fix/recommandations-revue
   ```

---

## Étape 2 : Validation réelle sur une VM macOS jetable

*(Voir aussi le détail dans [`validation-mac-jetable.md`](../validation-mac-jetable.md).)*

### Préparation
- [ ] Prendre un **instantané (snapshot)** de la VM macOS avant le test.
- [ ] Cloner le dépôt dans la VM et se placer dans le dossier `Mac_setup`.
- [ ] Créer un fichier `~/.zshrc` fictif contenant par exemple `export NVM_DIR="$HOME/.nvm"` et un `~/.zshrc.local` contenant `# perso` pour vérifier la protection et la préservation.

### Commandes à exécuter dans la VM
```bash
# 1. Diagnostic complet (lecture seule)
bash mac-setup.sh --status

# 2. Simulation du profil terminal (aucune modification)
bash scripts/setup-shell.sh --profile terminal

# 3. Installation réelle (vérifier le menu interactif de protection ~/.zshrc)
bash scripts/setup-shell.sh --profile terminal --apply

# 4. Vérification de l'idempotence (ne doit pas recréer de sauvegarde restaurable)
bash scripts/setup-shell.sh --profile terminal --apply

# 5. Mise à jour contrôlée (simulation puis application)
bash scripts/update-shell.sh
bash scripts/update-shell.sh --apply

# 6. Sauvegardes et retour arrière
bash rollback/rollback-shell.sh --list
bash rollback/rollback-shell.sh --verify
bash rollback/rollback-shell.sh --dry-run
bash rollback/rollback-shell.sh --apply
```

### Vérifications visuelles et fonctionnelles
- [ ] Le menu de protection de `~/.zshrc` s'affiche bien **avant** les installations Homebrew/Git/Yazi.
- [ ] `~/.zshrc.local` est intact et chargé à l'ouverture d'un nouveau shell.
- [ ] Ouvrir **Ghostty** et vérifier le prompt **Starship**, les icônes **JetBrainsMono Nerd Font**, `eza`, `bat`, `fzf`, `zoxide`, `yazi` (`y`).
- [ ] Basculer macOS entre **mode sombre** et **mode clair** pour vérifier l'adaptation Catppuccin Mocha / Latte.
- [ ] `rollback-shell.sh --list` distingue bien la sauvegarde restaurable de la session sans changement de configuration.
- [ ] Après `rollback-shell.sh --apply`, `~/.zshrc` d'origine (contenu et permissions) est bien rétabli.

---

## Étape 3 : Passage sur le Mac principal

*(À faire uniquement une fois l'étape 2 validée sur la VM.)*

1. *(Optionnel)* Après une première installation validée, figer les commits SHA-1 vérifiés d'Oh My Zsh et des 5 plugins Zsh dans [`config/plugins-lock.tsv`](../../config/plugins-lock.tsv).
2. Exécuter le diagnostic et la simulation sur le Mac principal (lecture seule, aucune modification) :
   ```bash
   bash mac-setup.sh --status
   bash mac-setup.sh
   ```
3. Une fois le plan de simulation relu et satisfaisant, lancer l'application réelle :
   ```bash
   bash mac-setup.sh --apply
   ```
   *(ou directement `bash scripts/setup-shell.sh --profile terminal --apply --log`).*
4. En cas de problème au redémarrage de Zsh, suivre [`recuperation-urgence.md`](../recuperation-urgence.md).
