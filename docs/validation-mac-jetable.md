# Procédure de validation sur un Mac jetable

Conformément à `AGENTS.md`, aucune modification ni aucun test fonctionnel n'est exécuté sur le Mac principal pendant le développement. Voici comment valider l'ensemble du projet sur un environnement macOS jetable (VM macOS, session utilisateur dédiée de test ou runner GitHub Actions).

> **État au 31 décembre 2026 :** les changements locaux après `e7ec564` restent à valider en CI et en VM. Voir la section [Suivi des validations](#5-suivi-des-validations) et la revue [`deepseek-review-2026-12-31.md`](deepseek-review-2026-12-31.md).

---

## 1. Préparation d'un environnement jetable

Options recommandées :
1. **Workflow GitHub Actions** : [`.github/workflows/ci-macos.yml`](../.github/workflows/ci-macos.yml) (push et demande de fusion vers `main` ou lancement manuel, ShellCheck sous Linux et tests sur `macos-15-intel`).
2. **Machine virtuelle macOS** (UTM, Tart, Parallels ou VMware Fusion) avec instantané (snapshot) avant le test.
3. **Compte utilisateur macOS jetable** créé uniquement pour les tests, puis supprimé après validation.

### Préparation d'une VM avec un `~/.zshrc` personnalisé

Avant de lancer les étapes ci-dessous dans une VM munie d'un instantané :

1. Cloner le dépôt dans la VM et se placer dans le dossier `Mac_setup`.
2. Créer un `~/.zshrc` fictif contenant par exemple `export NVM_DIR="$HOME/.nvm"`, et un `~/.zshrc.local` contenant `# perso`. Cela permet de vérifier la protection de `~/.zshrc` et la préservation de `~/.zshrc.local`.

Ne pas réaliser ces essais sur le Mac principal.

---

## 2. Étapes de validation

### A. Vérifications statiques (sans effet de bord)
```bash
for f in mac-setup.sh scripts/setup-shell.sh scripts/update-shell.sh scripts/formules.inc scripts/sauvegarde.inc scripts/lib/*.inc rollback/rollback-shell.sh tests/run-tests.sh; do
  /bin/bash -n "$f"
done
zsh -n config/zshrc
```

### B. Suite automatisée isolée (Python 3.11 ou supérieur, outils simulés)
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
3. Appliquer dans la VM avec le `~/.zshrc` personnalisé préparé au §1 et vérifier le menu de protection + la préservation de `~/.zshrc.local`.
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

### D. Vérifications visuelles et fonctionnelles

- [ ] Le menu de protection de `~/.zshrc` s'affiche **avant** les installations Homebrew/Git/Yazi.
- [ ] `~/.zshrc.local` est intact et chargé à l'ouverture d'un nouveau shell.
- [ ] Ouvrir **Ghostty** et vérifier le prompt **Starship**, les icônes **JetBrainsMono Nerd Font**, `eza`, `bat`, `fzf`, `zoxide`, `yazi` (`y`).
- [ ] Basculer macOS entre **mode sombre** et **mode clair** pour vérifier l'adaptation Catppuccin Mocha / Latte (ouvrir une nouvelle session Zsh après le changement).
- [ ] `rollback-shell.sh --list` distingue bien la sauvegarde restaurable de la session sans changement de configuration.
- [ ] Après `rollback-shell.sh --apply`, `~/.zshrc` d'origine (contenu et permissions) est bien rétabli.

---

## 3. Tableau des tests (réalisés vs restant à exécuter)

| # | Scénario | Statut local | Couvert par `tests/run-tests.sh` |
| --- | --- | --- | --- |
| 1 | Validation syntaxique Bash 3.2 | **Réalisé** | Oui (`t01`) |
| 2 | Validation syntaxique Zsh | **Réalisé** | Oui (`t02`) |
| 3 | Validation des fichiers TOML | Python 3.12 en CI | Oui (`t03`) |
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
| 38 | Interruption pendant Homebrew et restauration automatique | VM ou CI | Oui (`t38`) |
| 39 | Déploiement privé de Zsh et restauration des modes 600 et 644 | VM ou CI | Oui (`t39`) |
| 40 | Maintenance des casks de base avec et sans option | VM ou CI | Oui (`t40`) |
| 41 | Parents intermédiaires liés avant installation | VM ou CI | Oui (`t41`) |
| 42 | Ghostty et Droppy présents hors Homebrew | VM ou CI | Oui (`t42`) |
| 43 | Alias bat et intégration fzf disponible ou incompatible | VM ou CI | Oui (`t43`) |
| 44 | Alignement sur une révision Git simulée et idempotence | VM ou CI | Oui (`t44`) |

La validation TOML échoue si `tomllib` manque ou si aucun fichier TOML n’est trouvé.

### Vérifications complémentaires en VM

1. Dans Zsh interactif, vérifier `alias cat`, la coloration de `cat README.md` et le rendu brut de `/bin/cat README.md`. Tester aussi une version de fzf sans intégration Zsh et vérifier que le démarrage reste silencieux.
2. Après validation des plugins, relever `git -C ~/.oh-my-zsh rev-parse HEAD` et la même commande pour chaque dépôt sous `~/.oh-my-zsh/custom/plugins/` (adapter si `ZSH_CUSTOM` est défini). Reporter uniquement les six révisions validées dans [plugins-lock.tsv](../config/plugins-lock.tsv), avec une tabulation entre nom et SHA.
3. Sur un nouvel instantané, vérifier une installation avec verrou puis simuler et appliquer la mise à jour. Tester un dépôt propre dont la révision diffère du verrou. Vérifier le retour au SHA approuvé en HEAD détachée, puis l’absence de changement au second passage. Consigner les résultats avant utilisation sur le Mac principal.

## 4. Préparation d’une VM vierge depuis le choix 15

Sur une VM avec instantané, avant la suite automatisée, vérifier les cas suivants.

- En simulation, le choix 15 annonce les étapes sans fenêtre Apple ni téléchargement.
- En mode application, refuser chaque installation à son invite et vérifier que la suite ne démarre pas.
- Accepter les outils Apple, terminer le dialogue macOS et demander la revérification. Git doit afficher une version avant toute proposition d’installation Homebrew.
- Accepter Homebrew, vérifier la validation de l’empreinte et le diagnostic final. Relancer le choix 15 pour vérifier qu’aucune installation n’est proposée une seconde fois.
- Quitter puis rouvrir en simulation. Vérifier les choix 1 et 3 dans un terminal où Homebrew est hors du PATH.

La suite automatisée ne lance aucun de ces installateurs. Restaurer l’instantané pour retrouver la VM vierge.

---

## 5. Suivi des validations

| Validation | Dernier état connu | Date / référence |
| --- | --- | --- |
| Syntaxe Bash 3.2 et Zsh | ✅ OK en local | 31/12/2026, modifications locales après `e7ec564` |
| ShellCheck | OK en local, contrôle CI requis | 31/12/2026, ShellCheck 0.12.0 |
| Dernier run CI vert | ✅ `success` sur la PR #1 (36 tests) | 27/12/2026, commit `47859ad`, run `52034886451` |
| CI sur `main` pour ces changements | ❌ Pas encore exécutée | À lancer (recommandation R1) |
| Suite de tests isolés | ⏳ À exécuter en VM ou en CI | — |
| Validation fonctionnelle réelle (VM macOS) | ⏳ À faire | — |
| Préparation d’une VM vierge (choix 15) | ⏳ À faire | — |
| Déploiement sur le Mac principal | ⛔ En attente des étapes précédentes | — |

Mettre à jour ce tableau après chaque campagne en indiquant le numéro de run CI, le commit et la date.

---

## 6. Après la validation : passage sur le Mac principal

Une fois la validation en VM réussie et la CI verte sur `main`, suivre le protocole prudent détaillé dans la recommandation R12 de [`deepseek-review-2026-12-31.md`](deepseek-review-2026-12-31.md) :

- sauvegarde Time Machine et sauvegarde `--backup-only`, terminal de secours `/bin/zsh -f` ;
- diagnostic et simulation en lecture seule (`bash mac-setup.sh --status`, puis `bash mac-setup.sh`) ;
- déploiement progressif avec `--log`, profils `terminal` puis `dev`, `ia` et `apps` séparément en mode `selection` plutôt que le profil `complet` ;
- prudence avec `~/.zshrc` (choisir « Conserver » au premier essai ou migrer vers `~/.zshrc.local`) ;
- vérification du retour arrière (`bash rollback/rollback-shell.sh --verify`) avant de fermer le terminal de secours ;
- en cas de problème au démarrage de Zsh, suivre [`recuperation-urgence.md`](recuperation-urgence.md).
