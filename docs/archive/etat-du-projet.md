# État du projet — Mac_setup

> **Document historique — archivé le 31 décembre 2026.**
> Ce document n'est plus maintenu et son contenu peut être obsolète. Voir [`deepseek-review-2026-12-31.md`](../deepseek-review-2026-12-31.md) pour l'état et les recommandations à jour, [`validation-mac-jetable.md`](../validation-mac-jetable.md) pour la validation, et le [README](../../README.md) pour l'index de la documentation.

## 1. Ce qui est terminé

- **Architecture modulaire Bash 3.2** dans `scripts/lib/` (`commun.inc`, `verrou.inc`, `inventaire.inc`, `diagnostic.inc`, `zsh-protection.inc`, `homebrew.inc`, `git-plugins.inc`, `sauvegarde.inc`) tout en conservant les points d'entrée historiques (`setup-shell.sh`, `update-shell.sh`, `rollback-shell.sh`, `formules.inc`, `sauvegarde.inc`).
- **Assistant interactif principal** [`mac-setup.sh`](../../mac-setup.sh) avec affichage système, 14 actions groupées, sous-menus, confirmations supplémentaires en `--apply`, gestion propre de EOF et adaptation aux petits terminaux / `NO_COLOR`.
- **Protection avancée de `~/.zshrc`** : détection d'état, détection statique d'outils (NVM, Pyenv, Conda, Go, Cargo, Android SDK, SDKMAN, PATH...), décision préalable avant toute installation Homebrew/Git/Yazi avec contrôle d'empreinte avant déploiement, comparaison avec masquage des secrets, choix par défaut « conserver », préservation de `~/.zshrc.local`.
- **Diagnostic centralisé** (`--status` / `--check`) vérifiant macOS, architecture, shell, Bash, Zsh, Homebrew, Git, dépendances, sources, destinations, permissions, liens symboliques, conflits, sauvegardes, espace disque, verrou actif et installations partielles, bloquant `--apply` sur erreur critique.
- **Sécurisation Git** : inventaire unique, vérification de provenance (`remote.origin.url`), branche, upstream, propreté, sentinelle, `--ff-only`, révisions avant/après et fichier facultatif `config/plugins-lock.tsv`.
- **Gestion contrôlée de Homebrew** : 3 Brewfiles séparés, filtrage indépendant formules/casks, 4 modes (`manquants`, `maj`, `selection`, `ignorer`), `HOMEBREW_NO_AUTO_UPDATE=1` sur installations ciblées, gestion explicite des erreurs.
- **Sauvegardes versionnées (v2)** : manifeste v2 avec permissions vérifiées et restaurées sans réécriture inutile, empreintes SHA-256, compatibilité v1 et v0, distinction explicite des sessions sans changement de configuration, `etat-initial.txt`, `ajouts-session.tsv`, `--list`, `--verify`, `--only`, `--backup-only`.
- **Verrouillage concurrentiel** (`mkdir` atomique, écriture atomique de `owner`, attente brève si propriétaire en cours d'initialisation, reprise atomique sérialisée d'un verrou abandonné, pièges `INT`/`TERM`/`EXIT`).
- **Rapports finaux structurés**, codes de sortie normalisés et journalisation facultative protégée (`--log` en `--apply`).
- **Suite de 36 tests isolés** (`tests/run-tests.sh`) + **workflow GitHub Actions** (`.github/workflows/ci-macos.yml`) avec ShellCheck bloquant incluant les bibliothèques `.inc`.
- **Documentation complète** dans `README.md` et `docs/`.

---

## 2. Ce qui a été corrigé

- Écrasement sans demande interactive d'un `~/.zshrc` personnalisé.
- Absence de verrou contre les exécutions simultanées.
- Risque de dossiers temporaires orphelins (`*.mac-setup-$$`) en cas d'interruption (`INT`/`TERM`).
- Absence de vérification de provenance, de branche et d'upstream lors des mises à jour Git.
- Risque d'auto-mise à jour Homebrew implicite lors des installations ciblées (`HOMEBREW_NO_AUTO_UPDATE=1`).
- Duplication de la liste des plugins Zsh et des fonctions utilitaires entre scripts.
- Non-respect de la variable `NO_COLOR`.
- Absence de vérification de l'espace disque, des permissions d'écriture et des installations partielles au diagnostic.
- Absence d'options `--list`, `--verify` et `--only` sur `rollback-shell.sh`.
- Fenêtre de concurrence entre la création du verrou et l'écriture de `owner`, ainsi que la reprise concurrente d'un verrou abandonné.
- Décision `~/.zshrc` demandée après les installations Homebrew/Git/Yazi (désormais demandée en amont avec contrôle d'empreinte).
- Sélection automatique par `rollback-shell.sh` d'une session terminée sans changement de configuration au lieu de la dernière sauvegarde restaurable.
- Inclusion involontaire des formules CLI lorsqu'un profil personnalisé ne sélectionne que les casks de `config/Brewfile`.
- Écarts de permissions non détectés sur fichier au contenu identique et échecs de `chmod` ignorés lors du retour arrière.
- Neutralisation de ShellCheck (`|| true`) et omission directe des fichiers `.inc` dans le workflow CI.

---

## 3. Décisions techniques

- **Compatibilité Bash 3.2 stricte** : aucun tableau associatif (`declare -A`), aucun `mapfile`, aucune expansion `${var,,}`, garde sur les compteurs de tableaux sous `set -u`.
- **Verrouillage par `mkdir` atomique** : `flock` n'étant pas disponible par défaut sur macOS, `mkdir` atomique + fichier `owner` (PID) offre une synchronisation portable sans dépendance externe.
- **Aucune exécution Ruby sur les Brewfiles** : lecture ligne par ligne par regex stricte dans `inventaire.inc`.
- **Aucun SHA inventé** : `config/plugins-lock.tsv` est fourni commenté pour que l'utilisateur y inscrive uniquement des révisions qu'il a lui-même vérifiées.

---

## 4. Validations réalisées (statiques uniquement)

- Analyse syntaxique `/bin/bash -n` (Bash 3.2.57) sur tous les scripts et bibliothèques.
- Analyse syntaxique `/bin/zsh -n` sur `config/zshrc`.
- Vérification de conformité des 3 Brewfiles (`config/Brewfile`, `config/Brewfile.ia`, `config/Brewfile.apps`) par analyse statique en lecture seule.
- Relecture statique des fichiers `.toml` (parseur `tomllib` absent de `/usr/bin/python3` 3.9.6 sur le Mac courant ; validation automatisée prévue dans `tests/run-tests.sh` sur Python 3.11+).
- Revue statique complète du code et des différences Git.

---

## 5. Validations restantes (à exécuter sur macOS jetable)

- Exécution de la suite `MAC_SETUP_ALLOW_DISPOSABLE_TESTS=1 /bin/bash tests/run-tests.sh` dans une VM macOS ou via GitHub Actions.
- Test de bout en bout en conditions réelles (Homebrew réel, clonage Git réel, `ya pkg add`, affichage Ghostty / Starship / Yazi, restauration réelle).
- Analyse `shellcheck` (outil non installé sur le Mac courant ; prévu dans le workflow CI).

---

## 6. Limitations connues

- Le retour arrière restaure les fichiers de configuration mais ne peut pas garantir le retour à une version précise des formules/casks Homebrew.
- Les dossiers parents symboliques (ex. `~/.config` lié) sont volontairement refusés par sécurité.
- Le filtrage des secrets dans `diff` et les journaux repose sur des motifs courants (noms de variables et préfixes de jetons) et ne peut pas garantir la détection d'un secret au format totalement atypique.
- `mac-setup.sh` nécessite un terminal interactif pour son menu (utiliser `--status` ou les scripts individuels en non-interactif).

---

## 7. Prochaines améliorations recommandées

1. Exécuter le workflow `.github/workflows/ci-macos.yml` après publication sur GitHub et corriger tout avertissement `shellcheck` éventuel.
2. Effectuer une passe complète sur une VM macOS vierge (Apple Silicon et Intel si pertinent) avant utilisation sur le Mac principal.
3. Si souhaité, figer les révisions des plugins Zsh dans `config/plugins-lock.tsv` après la première installation vérifiée.
