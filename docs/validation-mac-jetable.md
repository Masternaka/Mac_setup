# Procédure de validation sur un Mac jetable

Conformément à `AGENTS.md`, aucune modification ni aucun test fonctionnel n'est exécuté sur le Mac principal pendant le développement. Voici comment valider l'ensemble du projet sur un environnement macOS jetable (VM macOS, session utilisateur dédiée de test ou runner GitHub Actions).

---

## 1. Préparation d'un environnement jetable

Options recommandées :
1. **Workflow GitHub Actions** : [`.github/workflows/ci-macos.yml`](../.github/workflows/ci-macos.yml) (déclenchement manuel `workflow_dispatch` sur `macos-latest`).
2. **Machine virtuelle macOS** (UTM, Tart, Parallels ou VMware Fusion) avec instantané (snapshot) avant le test.
3. **Compte utilisateur macOS jetable** créé uniquement pour les tests, puis supprimé après validation.

---

## 2. Étapes de validation

### A. Vérifications statiques (sans effet de bord)
```bash
for f in mac-setup.sh scripts/setup-shell.sh scripts/update-shell.sh scripts/formules.inc scripts/sauvegarde.inc scripts/lib/*.inc rollback/rollback-shell.sh tests/run-tests.sh; do
  /bin/bash -n "$f"
done
zsh -n config/zshrc
```

### B. Suite automatisée isolée (37 tests, bouchons simulés)
```bash
MAC_SETUP_ALLOW_DISPOSABLE_TESTS=1 /bin/bash tests/run-tests.sh
```

### C. Validation manuelle en conditions réelles (VM macOS uniquement)
1. Lancer le diagnostic :
   ```bash
   bash mac-setup.sh --status
   ```
2. Lancer une simulation complète :
   ```bash
   bash scripts/setup-shell.sh --profile terminal
   ```
3. Appliquer dans la VM avec un `~/.zshrc` préexistant contenant `export NVM_DIR="$HOME/.nvm"` et vérifier le menu de protection + la préservation de `~/.zshrc.local`.
4. Tester l'idempotence en relançant `bash scripts/setup-shell.sh --profile terminal --apply`.
5. Ouvrir Ghostty et vérifier le prompt Starship, `eza`, `bat`, `fzf`, `zoxide`, `yazi` (`y`) et le passage mode sombre/clair.
6. Tester la mise à jour en simulation puis réelle :
   ```bash
   bash scripts/update-shell.sh
   bash scripts/update-shell.sh --apply
   ```
7. Tester la liste, la vérification et la restauration :
   ```bash
   bash rollback/rollback-shell.sh --list
   bash rollback/rollback-shell.sh --verify
   bash rollback/rollback-shell.sh --dry-run
   bash rollback/rollback-shell.sh --apply
   ```

---

## 3. Tableau des tests (réalisés vs restant à exécuter)

| # | Scénario | Statut local | Couvert par `tests/run-tests.sh` |
| --- | --- | --- | --- |
| 1 | Validation syntaxique Bash 3.2 | **Réalisé** | Oui (`t01`) |
| 2 | Validation syntaxique Zsh | **Réalisé** | Oui (`t02`) |
| 3 | Validation des fichiers TOML | Relecture manuelle (`tomllib` absent sur Python 3.9) | Oui (`t03`) |
| 4 | Validation des Brewfiles (lecture statique) | **Réalisé** | Oui (`t04`) |
| 5 | Simulation sans modification | À exécuter en jetable | Oui (`t05`) |
| 6 | Installation sur environnement vierge | À exécuter en jetable | Oui (`t06`) |
| 7 | Installation avec configurations existantes | À exécuter en jetable | Oui (`t07`) |
| 8 | Deux installations successives (idempotence) | À exécuter en jetable | Oui (`t08`) |
| 9 | Interruption pendant installation (`SIGTERM`) | À exécuter en jetable | Oui (`t09`) |
| 10 | Erreur Homebrew | À exécuter en jetable | Oui (`t10`) |
| 11 | Git en erreur ou version vide | À exécuter en jetable | Oui (`t11`) |
| 12 | Dépôt Git avec modifications locales | À exécuter en jetable | Oui (`t12`) |
| 13 | Provenance Git incorrecte | À exécuter en jetable | Oui (`t13`) |
| 14 | Sauvegarde valide (`--verify`) | À exécuter en jetable | Oui (`t14`) |
| 15 | Sauvegarde incomplète (sceau absent) | À exécuter en jetable | Oui (`t15`) |
| 16 | Manifeste corrompu | À exécuter en jetable | Oui (`t16`) |
| 17 | Fichier modifié après installation | À exécuter en jetable | Oui (`t17`) |
| 18 | Restauration complète | À exécuter en jetable | Oui (`t18`) |
| 19 | Restauration répétée (idempotence) | À exécuter en jetable | Oui (`t19`) |
| 20 | Liens symboliques (parent lié refusé) | À exécuter en jetable | Oui (`t20`) |
| 21 | Chemins avec espaces | À exécuter en jetable | Oui (`t21`) |
| 22 | Permissions insuffisantes | À exécuter en jetable | Oui (`t22`) |
| 23 | Verrou déjà présent (actif) | À exécuter en jetable | Oui (`t23`) |
| 24 | Verrou abandonné | À exécuter en jetable | Oui (`t24`) |
| 25 | Homebrew inutilisable, simulation indicative et blocage avant écriture | À exécuter en jetable | Oui (`t25`) |
| 26 | Annulation par l'utilisateur | À exécuter en jetable | Oui (`t26`) |
| 27 | Fin d'entrée standard (EOF) | À exécuter en jetable | Oui (`t27`) |
| 28 | Vérification des codes de sortie | À exécuter en jetable | Oui (`t28`) |
| 29 | Vérification des rapports finaux | À exécuter en jetable | Oui (`t29`) |
| 30 | Conservation des fichiers personnels | À exécuter en jetable | Oui (`t30`) |
| 31 | Verrou en initialisation et reprise concurrente | À exécuter en jetable | Oui (`t31`) |
| 32 | Décision `~/.zshrc` avant installations et garde-fou d'empreinte | À exécuter en jetable | Oui (`t32`) |
| 33 | Sessions sans changement de config vs sauvegardes restaurables | À exécuter en jetable | Oui (`t33`) |
| 34 | Sélection casks Homebrew sans formules CLI (4 combinaisons) | À exécuter en jetable | Oui (`t34`) |
| 35 | Détection/correction des permissions au rollback et échec `chmod` | À exécuter en jetable | Oui (`t35`) |
| 36 | Workflow CI ShellCheck bloquant incluant les `.inc` | À exécuter en jetable | Oui (`t36`) |
| 37 | Clé racine `$schema` dans les sources et les copies installées de Yazi | À exécuter en jetable | Oui (`t37`) |

## Préparation d’une VM vierge depuis le choix 15

Sur une VM avec instantané, avant la suite automatisée, vérifier les cas suivants.

- En simulation, le choix 15 annonce les étapes sans fenêtre Apple ni téléchargement.
- En mode application, refuser chaque installation à son invite et vérifier que la suite ne démarre pas.
- Accepter les outils Apple, terminer le dialogue macOS et demander la revérification. Git doit afficher une version avant toute proposition d’installation Homebrew.
- Accepter Homebrew, vérifier la validation de l’empreinte et le diagnostic final. Relancer le choix 15 pour vérifier qu’aucune installation n’est proposée une seconde fois.
- Quitter puis rouvrir en simulation. Vérifier les choix 1 et 3 dans un terminal où Homebrew est hors du PATH.

La suite automatisée ne lance aucun de ces installateurs. Restaurer l’instantané pour retrouver la VM vierge.
