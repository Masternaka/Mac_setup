# Revue DeepSeek — Mac_setup

- **Date :** 31 décembre 2026
- **Commit audité :** `6e811ef` (`main`, identique à `origin/main`)
- **Auteur :** DeepSeek, à la demande de Gabriel
- **Nature :** revue statique en lecture seule. Aucun script du projet n'a été exécuté, aucune correction de code n'a été appliquée et rien n'a été modifié sur la machine.
- **Objet :** état des lieux, vérifications réalisées et recommandations priorisées.
- **Mise à jour :** 31 décembre 2026 — consolidation documentaire appliquée (voir R10).

---

> **Suivi du 31 décembre, après `e7ec564`** — Le rapport et sa liste de contrôle ci-dessous décrivent la revue d’origine. Les modifications locales couvrent R2 à R7 et R9 à R11. L’alias `cat` vers `bat` est conservé à la demande de Gabriel. Pour R1, R8 et R12, voir le [suivi des validations](validation-mac-jetable.md#5-suivi-des-validations). La CI sur ces changements, les essais en VM et le choix des révisions réelles restent à faire.

## 1. Synthèse

La base du projet est solide : scripts modulaires compatibles Bash 3.2, mode simulation par défaut, verrouillage, sauvegardes versionnées, diagnostic et retour arrière. Le dépôt local est propre et aligné sur `origin/main`.

En revanche, trois écarts importants subsistent avant de considérer le projet prêt pour le Mac principal :

1. **La CI n'a pas validé l'état actuel de `main`.** Le dernier run vert portait sur la PR #1 au commit `47859ad` (36 tests). Cinq commits ont été ajoutés depuis (préparation d'un Mac vierge, correctifs Yazi/thèmes, réorganisation du menu, audit de fiabilité), dont le 37e test, sans aucun run sur `main`.
2. **L'audit de fiabilité du 27 décembre n'est quasiment pas implémenté**, en particulier les deux points qui protègent un Mac déjà configuré : création du manifeste avant les installations (1.2) et détection des applications présentes hors Homebrew (1.3).
3. **La documentation a dérivé** par rapport au dépôt (nombre de tests, nombre d'actions, PR #1 déjà fusionnée, `macos-latest` au lieu de `macos-15-intel`).

Aucune validation fonctionnelle réelle (VM macOS, Homebrew, clones Git, rendu Ghostty/Starship/Yazi) n'est attestée dans le dépôt à ce jour.

### Tableau de bord des recommandations

| Priorité | Réf. | Recommandation | Effort |
| --- | --- | --- | --- |
| P0 | R1 | Lancer la CI sur `main` et corriger les éventuels échecs | Faible |
| P0 | R2 | Ajouter le déclencheur `push` sur `main` et corriger le libellé « 36 cas » | Faible |
| P1 | R3 | Ne plus créer le manifeste avant les installations (audit 1.2) | Moyen |
| P1 | R4 | Détecter les applications déjà installées hors Homebrew (audit 1.3) | Moyen |
| P1 | R5 | Préserver/forcer les permissions `600` sur `~/.zshrc` (audit 2.3) | Faible |
| P1 | R6 | Encadrer `fzf --zsh` et revoir l'alias `cat` (audit 2.2) | Faible |
| P2 | R7 | Vérifier toute la chaîne des parents dès le diagnostic (audit 1.1) | Moyen |
| P2 | R8 | Figer les révisions Git après validation en VM (audit 2.1) | Faible |
| P2 | R9 | Clarifier la mise à jour des casks et le périmètre du profil `complet` (audit 3.2) | Moyen |
| P2 | R10 | Mettre à jour la documentation et les libellés | Faible |
| P2 | R11 | Fiabiliser les validations (`t03`/TOML, ShellCheck, suite complète) | Faible à moyen |
| P2 | R12 | Suivre le protocole prudent avant le Mac principal | Procédure |

---

## 2. Vérifications réalisées

### 2.1 Dépôt Git

- `git status` : arbre de travail propre, branche `main` à jour avec `origin/main`.
- `HEAD` local = `origin/main` = `6e811efc04688f04c7ae6eb8c34b5c5fc84efa23`.
- Dernier commit : `6e811ef` du 27 décembre 2026 (`docs: ajouter les recommandations de fiabilité`).
- PR #1 (`fix/recommandations-revue`) fusionnée le 27 décembre 2026 à 20:22:50 UTC (commit de merge `68c5f62`) ; la branche n'existe plus, localement ni à distance.
- Commits postérieurs au dernier run CI vert : `545f892`, `68c5f62`, `3a5f005`, `9245c2d`, `6e811ef`.

### 2.2 Vérifications statiques effectuées localement

- `/bin/bash -n` (Bash 3.2.57) : **OK** sur les 15 fichiers vérifiés (`mac-setup.sh`, `scripts/setup-shell.sh`, `scripts/update-shell.sh`, `scripts/formules.inc`, `scripts/sauvegarde.inc`, `scripts/lib/*.inc`, `rollback/rollback-shell.sh`, `tests/run-tests.sh`).
- `zsh -n config/zshrc` (Zsh 5.9) : **OK**.
- `git diff --check` non nécessaire : aucune modification en cours.

### 2.3 Ce qui n'a pas été exécuté, et pourquoi

- **Suite de tests non lancée** : elle est réservée à un environnement jetable et écrit dans des dossiers temporaires hors du projet ; les règles du projet interdisent toute exécution de script de test sur la machine en cours.
- **ShellCheck non lancé** : outil absent du Mac courant (`command -v shellcheck` vide) ; il n'a pas été installé. Seule la CI peut le vérifier.
- **Validation TOML non réalisée localement** : `tomllib` est absent de Python 3.9.6. Voir R11 : le test `t03` passe silencieusement dans ce cas, ce qui peut donner un faux vert.

### 2.4 État de la CI (via `gh`, lecture seule)

- Dernier run vert : `52034886451`, `success`, déclenché par `pull_request` sur la branche `fix/recommandations-revue`, le 27 décembre 2026 à 00:58:40 UTC, pour le commit `47859ad` — soit **avant** les cinq derniers commits de `main`.
- `gh run list --branch main` : **aucun run**.
- Le workflow [`.github/workflows/ci-macos.yml`](../.github/workflows/ci-macos.yml) ne se déclenche que sur `pull_request` et `workflow_dispatch` ; il n'y a pas de déclencheur `push`.
- Le libellé de l'étape de tests indique encore `36 cas` ([ci-macos.yml:51](../.github/workflows/ci-macos.yml#L51)) alors que la suite contient 37 tests (`t01` à `t37`), le test `t37` ayant été ajouté dans `9245c2d`.

---

## 3. Recommandations détaillées

### R1 — P0 — Lancer la CI sur `main` sans attendre

**Constat.** L'état actuel de `main` n'a jamais été validé par la CI : ni ShellCheck, ni la suite de 37 tests. Le seul feu vert connu concerne un commit antérieur de la branche de PR.

**Action recommandée.** Déclencher manuellement le workflow sur `main` :

```bash
gh workflow run ci-macos.yml --ref main
gh run list --branch main --limit 5
```

(sinon : GitHub → Actions → « Validation Mac_setup (macOS jetable) » → Run workflow → branche `main`).

**Critère d'acceptation.** Un run vert sur `6e811ef` (ou sur le commit courant une fois les correctifs ci-dessous appliqués), avec ShellCheck et les 37 tests réussis. Corriger les éventuels échecs avant de poursuivre.

---

### R2 — P0 — Rendre la CI automatique sur `main` et corriger le libellé

**Constat.** Le workflow ne s'exécute pas sur `push` vers `main`, donc les fusions et les commits directs échappent à toute validation. Le libellé affiche encore « 36 cas » alors que `tests/README.md` et `docs/validation-mac-jetable.md` annoncent 37 tests.

**Action recommandée.**

1. Ajouter le déclencheur `push` sur `main` :

```yaml
on:
  push:
    branches: [main]
  pull_request:
    branches: [main]
  workflow_dispatch:
```

2. Remplacer le libellé `Suite de tests isolés (36 cas)` par `Suite de tests isolés (37 cas)` (ou un libellé sans nombre pour éviter toute dérive future).

**Critère d'acceptation.** Un push sur `main` déclenche le workflow ; le libellé correspond au nombre réel de tests ; le workflow reste déclenchable manuellement.

---

### R3 — P1 — Ne plus créer le manifeste avant les installations (audit 1.2)

**Constat.** En mode `--apply`, [`ensure_backup_dir`](../scripts/setup-shell.sh#L375) est appelé avant Homebrew, Git et Yazi ([setup-shell.sh:709](../scripts/setup-shell.sh#L709)) ; cette fonction crée immédiatement `manifest.tsv` ([setup-shell.sh:391](../scripts/setup-shell.sh#L391)) sans sceau `manifest.sha256`. Si le script est interrompu pendant `brew install`, un `git pull` ou une étape Yazi, il reste un dossier `shell-*` incomplet en tête de pile. Or `rollback-shell.sh` refuse de sélectionner automatiquement une sauvegarde incomplète. Le marqueur `session-sans-config` ajouté précédemment ne couvre que les sessions **terminées** sans changement de configuration, pas les sessions interrompues.

**Risque.** Après une interruption, le retour arrière automatique est bloqué et l'utilisateur doit intervenir manuellement alors qu'aucune configuration n'a encore été modifiée.

**Action recommandée.** Choisir l'une des deux voies suivantes, la première étant préférable :

- **Option A (recommandée) :** ne créer `manifest.tsv` qu'au moment de l'étape 4 (`etape_configurations`), tout en conservant les métadonnées de session (`etat-initial.txt`, `ajouts-session.tsv`) dans un dossier de session distinct ou dans des fichiers de métadonnées sans manifeste.
- **Option B (minimale) :** conserver la création anticipée, mais écrire explicitement un marqueur `session-interrompue` dans le piège `EXIT`/`INT`/`TERM` lorsqu'une session non scellée se termine, puis faire en sorte que `rollback-shell.sh` signale et ignore ce dossier dans la sélection automatique.

Dans les deux cas, conserver la règle actuelle : une sauvegarde corrompue ou incomplète ne doit jamais provoquer de repli silencieux vers une sauvegarde antérieure (comportement couvert par `t15`, `t16`, `t33`) ; seule une interruption explicitement identifiée peut être écartée de la sélection automatique.

**Tests à ajouter.** Interruption `SIGTERM` pendant l'étape Homebrew ou Git → `rollback-shell.sh --list` montre la session interrompue, `--verify` sélectionne la dernière sauvegarde complète antérieure et `--apply` restaure correctement ; vérifier que les tests existants `t09`, `t15`, `t16`, `t33` restent verts.

**Critère d'acceptation.** Une interruption avant l'étape de configuration ne bloque plus le retour arrière automatique.

---

### R4 — P1 — Détecter les applications déjà installées hors Homebrew (audit 1.3)

**Constat.** Le diagnostic et [`homebrew.inc`](../scripts/lib/homebrew.inc) ne consultent que `brew list --cask -1`. Une application installée manuellement dans `/Applications` ou `~/Applications` (Ghostty, ou une application de `Brewfile.apps`) n'est pas reconnue. `brew install --cask` échouera alors sur un conflit de dossier existant, et certains casks `.pkg` peuvent demander un mot de passe administrateur.

**Action recommandée.**

1. Dans [`diagnostic.inc`](../scripts/lib/diagnostic.inc), inspecter `/Applications` et `~/Applications` pour les casks des trois Brewfiles et signaler explicitement : « application présente hors Homebrew » (avec le chemin du bundle).
2. Prévoir une correspondance cask → bundle d'application (table explicite dans l'inventaire, ou lecture en lecture seule de `brew info --cask --json=v2` quand Homebrew est disponible), plutôt qu'une heuristique fragile sur les noms.
3. Dans `traiter_brewfile`, traiter une application déjà présente hors Homebrew comme un conflit : ne pas planifier `brew install --cask` sans confirmation explicite ; laisser l'utilisateur choisir de conserver l'application existante, ou d'installer via Homebrew en connaissance de cause.
4. Rendre les racines `/Applications` et `~/Applications` surchargeables pour les tests isolés (par exemple via une variable d'environnement dédiée), afin de tester sans toucher au système réel.

**Critère d'acceptation.** Un faux `/Applications/Ghostty.app` fait apparaître un avertissement au diagnostic et n'entraîne pas de plan d'installation aveugle. Le comportement est couvert par un test isolé.

---

### R5 — P1 — Préserver ou forcer les permissions `600` sur `~/.zshrc` (audit 2.3)

**Constat.** `copier_et_verifier` utilise `cp -pRP`, qui applique les permissions du dépôt Git (généralement `644`). Si le `~/.zshrc` existant était en `600`, le fichier déployé devient lisible par les autres comptes locaux du Mac. Le retour arrière restaure déjà les permissions (correctif `t35`), mais le déploiement ne les protège pas.

**Action recommandée.**

- Lors du déploiement de `~/.zshrc`, forcer `chmod 600` sur la destination après le remplacement atomique, ou au minimum conserver `600` si le fichier d'origine était en `600`. Le choix « forcer 600 » est le plus simple et le plus sûr pour un fichier de configuration shell personnel.
- Vérifier le mode obtenu après `chmod` et faire échouer le déploiement en cas d'échec.
- Laisser le fichier source `config/zshrc` du dépôt inchangé ; seule la copie installée est concernée.
- Ajouter un test : installation avec `~/.zshrc` existant en `600` puis en `644` → fichier déployé en `600` ; retour arrière → permissions d'origine rétablies.

**Critère d'acceptation.** Après `setup-shell.sh --apply`, `stat -f '%Lp' ~/.zshrc` retourne `600`.

---

### R6 — P1 — Encadrer `fzf --zsh` et revoir l'alias `cat` (audit 2.2)

**Constat.** Dans [`config/zshrc`](../config/zshrc) :

- ligne 118 : `source <(fzf --zsh)` s'exécute sans garde-fou. Avec un `fzf < 0.48` déjà installé et conservé (mode Homebrew `manquants`), chaque ouverture de terminal affiche une erreur.
- ligne 72 : `alias cat="bat --paging=never"` combiné au style `numbers,changes,header` de [`config/bat/config`](../config/bat/config) ajoute numéros de ligne et bordures, ce qui complique le copier-coller.

**Action recommandée.**

1. Remplacer l'initialisation `fzf` par un garde-fou silencieux :

```zsh
if fzf_init="$(fzf --zsh 2>/dev/null)"; then
  eval "$fzf_init"
fi
```

2. Choisir l'une des deux options pour `cat` :
   - `alias cat="bat --paging=never --plain"` ; ou
   - ne plus aliaser `cat` et appeler `bat` explicitement.

**Critère d'acceptation.** Aucune erreur à l'ouverture d'un shell avec `fzf < 0.48` ; `cat` reste utilisable pour un copier-coller propre, ou redevient le `cat` natif.

---

### R7 — P2 — Vérifier toute la chaîne des parents dès le diagnostic (audit 1.1)

**Constat.** Le diagnostic contrôle explicitement le lien symbolique `~/.config` ([diagnostic.inc:379](../scripts/lib/diagnostic.inc#L379)) et l'accès en écriture de chaque destination via `verifier_acces_ecriture_potentiel` ([diagnostic.inc:421](../scripts/lib/diagnostic.inc#L421)), mais cet helper ne remonte qu'au premier ancêtre existant et ne signale que le lien symbolique de la cible elle-même. Les sous-dossiers intermédiaires (`~/.config/ghostty`, `~/.config/yazi`, `~/.config/bat`, `~/.oh-my-zsh`, `~/.oh-my-zsh/custom`, `~/.oh-my-zsh/custom/plugins`) ne sont pas tous contrôlés, pas plus que les chemins des dépôts Git.

**Risque.** Le diagnostic peut passer, `setup-shell.sh --apply` installe alors Homebrew, Git et Yazi, puis échoue à l'étape 4 lors du déploiement des configurations.

**Action recommandée.** Étendre `executer_diagnostic_complet` pour parcourir toute la chaîne de parents de chaque destination de `CONFIG_FILES_INVENTAIRE`, des dépôts Git, des flavors Yazi et du dossier de sauvegardes. Signaler comme erreur critique tout parent symbolique ou non-dossier (conformément à la politique de refus déjà appliquée par `verifier_parents`). Ajouter un test avec un parent intermédiaire symbolique : le diagnostic doit échouer avant toute installation.

**Critère d'acceptation.** Un parent intermédiaire symbolique est détecté au diagnostic, avant l'étape Homebrew/Git/Yazi.

---

### R8 — P2 — Figer les révisions des dépôts Git après validation en VM (audit 2.1)

**Constat.** [`config/plugins-lock.tsv`](../config/plugins-lock.tsv) reste entièrement commenté. Oh My Zsh et les cinq plugins Zsh suivent donc la tête de branche `master` sur GitHub, et leur code est chargé à chaque ouverture de Zsh.

**Action recommandée.** Une fois l'installation validée sur une VM (ne pas inventer de SHA) :

```bash
git -C ~/.oh-my-zsh rev-parse HEAD
git -C ~/.oh-my-zsh/custom/plugins/<nom> rev-parse HEAD
```

Inscrire les six révisions vérifiées dans `config/plugins-lock.tsv`, puis tester une installation/une mise à jour avec verrou actif. Vérifier au passage le comportement de `update-shell.sh` lorsque le SHA verrouillé diffère de la tête distante, et documenter cette procédure dans le README ou dans le guide de validation.

**Critère d'acceptation.** Les six lignes sont renseignées avec des SHA réellement vérifiés en VM, et le verrouillage est couvert par un test ou une vérification documentée.

---

### R9 — P2 — Clarifier la mise à jour des casks et le périmètre du profil `complet` (audit 3.2)

**Constat.**

- [`scripts/update-shell.sh`](../scripts/update-shell.sh#L188) appelle `traiter_brewfile "$CONFIG_DIR/Brewfile" "maj" 1 0` : seules les formules CLI sont mises à jour. Les casks de `config/Brewfile` (`ghostty`, `font-jetbrains-mono-nerd-font`) ne le sont pas, même si `--include-ia` et `--include-apps` existent pour les casks des autres Brewfiles.
- Le profil `complet` correspond à `dev + ia + apps` ([setup-shell.sh:277-282](../scripts/setup-shell.sh#L277)) et le choix 7 du menu l'installe d'un bloc ([mac-setup.sh:586](../mac-setup.sh#L586)), y compris les applications tierces de `config/Brewfile.apps`.

**Action recommandée.**

1. Ajouter une option explicite (par exemple `--include-core-casks` ou `--include-casks`) permettant d'inclure les casks de `config/Brewfile` dans la mise à jour, avec une proposition claire dans le menu de maintenance (choix 9). Garder le comportement actuel par défaut si tu préfères la prudence, mais que le choix soit visible et documenté.
2. Pour le profil `complet` : soit retirer `Brewfile.apps` de ce profil, soit ajouter une confirmation listant les applications tierces concernées et recommander une installation séparée en mode `selection` sur un Mac principal déjà configuré.
3. Mettre à jour le README et l'aide du menu pour refléter le comportement retenu.

**Critère d'acceptation.** La mise à jour des casks cœurs est possible et visible dans le plan ; le périmètre du profil `complet` est explicite et documenté ; un test vérifie le plan de mise à jour avec et sans l'option.

---

### R10 — P2 — Mettre à jour la documentation et les libellés

**Mise à jour du 31 décembre 2026 — consolidation appliquée.** Les documents obsolètes `etat-du-projet.md`, `prochaines-etapes.md`, `recommandations-revue.md` et `recommandations-fiabilite-securite.md` ont été archivés dans [`archive/`](archive/) avec un bandeau historique. Les éléments utiles de l'ancien guide ont été reportés dans [`validation-mac-jetable.md`](validation-mac-jetable.md) (préparation de la VM, vérifications visuelles, suivi des validations, renvoi vers le protocole Mac principal), et le runner CI y est corrigé en `macos-15-intel`. Le README indexe les documents actifs et le dossier d'archive.

**Reste à corriger.** Les documents archivés ne sont plus maintenus ; leurs mentions obsolètes sont conservées pour l'historique (voir [`archive/README.md`](archive/README.md)).

| Fichier | Passage à corriger | Correction proposée |
| --- | --- | --- |
| [`.github/workflows/ci-macos.yml`](../.github/workflows/ci-macos.yml) | ligne 51 : « 36 cas » | 37 cas, ou libellé sans nombre (avec R2) |
| `README.md` | — | À vérifier après les modifications R2 et R9 |

**Critère d'acceptation.** Les documents actifs ne contiennent plus de mention obsolète ; le libellé CI correspond au nombre réel de tests.

---

### R11 — P2 — Fiabiliser les validations (TOML, ShellCheck, suite complète)

**Constat.**

- `t03_toml` ([tests/run-tests.sh:305](../tests/run-tests.sh#L305)) importe `tomllib` et, en cas d'`ImportError`, sort avec le code `0`. Le test passe donc alors qu'aucun fichier TOML n'a été validé. Python 3.9.6 (présent sur ce Mac) n'a pas `tomllib` ; le runner macOS pourrait être dans le même cas. C'est un faux vert possible.
- La suite complète de 37 tests et ShellCheck n'ont pas été exécutés sur le commit courant de `main` (voir R1).
- ShellCheck est absent du Mac local ; seule la CI peut le vérifier.

**Action recommandée.**

1. Rendre `t03` explicite : soit échouer si `tomllib` est absent, soit afficher un statut « ignoré » distinct et non un succès silencieux. Dans la CI, ajouter une étape Python 3.11+ (par exemple `actions/setup-python` avec Python 3.12) avant la suite de tests pour que la validation TOML soit réellement exécutée.
2. Après R2, exécuter la CI sur `main` et corriger tout avertissement ShellCheck ou échec de test ; ne pas neutraliser les erreurs (pas de `|| true`).
3. Consigner dans `docs/validation-mac-jetable.md` le résultat du run CI (numéro, commit, date) une fois vert.

**Critère d'acceptation.** `t03` ne peut plus passer sans avoir validé les TOML ; un run CI vert existe sur le commit courant de `main` ; les résultats sont tracés dans la documentation.

---

### R12 — P2 — Protocole prudent avant le Mac principal

**Constat.** Aucune validation fonctionnelle réelle n'est attestée. Les règles du projet interdisent d'appliquer les scripts sur la machine en cours depuis l'agent ; le déploiement doit être fait manuellement par l'utilisateur, après validation en VM.

**Procédure recommandée.**

1. **Valider d'abord sur une VM macOS jetable** en suivant [validation-mac-jetable.md](validation-mac-jetable.md) (snapshot avant test, `--status`, profils `terminal`, idempotence, mise à jour, rollback, vérifications visuelles Ghostty/Starship/Yazi) et le choix 15 sur une VM vierge.
2. **Sauvegarder avant toute action sur le Mac principal :** instantané Time Machine ou sauvegarde système, puis :
   ```bash
   bash scripts/setup-shell.sh --backup-only --apply
   ```
   Garder un terminal de secours ouvert avec un shell vierge : `/bin/zsh -f`.
3. **Analyser en lecture seule :**
   ```bash
   bash mac-setup.sh --status
   bash mac-setup.sh
   ```
   Relire les conflits signalés (outils détectés dans `~/.zshrc` : NVM, Pyenv, Conda, Go, Cargo, `PATH`, etc.).
4. **Déployer progressivement avec journalisation (`--log`) :** commencer par le profil `terminal`, puis `dev` ; installer `ia` et `apps` séparément en mode Homebrew **sélection individuelle** (`--brew-mode selection`) plutôt que via le profil `complet`.
5. **Protéger `~/.zshrc` :** choisir **Conserver** au premier essai, ou migrer les blocs personnels vers `~/.zshrc.local` (jamais écrasé) après vérification de la sauvegarde.
6. **Vérifier l'intégrité du retour arrière avant de fermer le terminal de secours :**
   ```bash
   bash rollback/rollback-shell.sh --verify
   ```
   En cas de problème au démarrage de Zsh, suivre [recuperation-urgence.md](recuperation-urgence.md).

**Critère d'acceptation.** Validation VM complète et documentée avant toute exécution réelle sur le Mac principal ; sauvegarde et terminal de secours vérifiés le jour du déploiement.

---

## 4. Ordre d'exécution proposé

1. **Immédiat :** R1 puis R2 (CI sur `main`, déclencheur `push`, libellé).
2. **Correctifs de fiabilité avant le Mac principal :** R3, R4, R5, R6, avec tests associés.
3. **Compléments :** R7, R9, R11, puis la partie restante de R10 (libellé CI et vérification finale).
4. **Après validation en VM :** R8 (figement des SHA).
5. **Déploiement :** R12, uniquement après un run CI vert et une validation VM réussie.

---

## 5. Checklist de sortie

- [ ] CI verte sur le commit courant de `main` : ShellCheck bloquant + syntaxe Bash/Zsh + 37 tests.
- [ ] Workflow déclenché automatiquement sur `push` vers `main` ; libellé des tests à jour.
- [ ] Une interruption pendant Homebrew/Git/Yazi ne bloque plus la sélection automatique du retour arrière.
- [ ] Les applications déjà présentes hors Homebrew sont signalées au diagnostic et ne déclenchent pas d'installation aveugle.
- [ ] `~/.zshrc` déployé avec des permissions `600`, restauré avec ses permissions d'origine au rollback.
- [ ] `fzf --zsh` protégé ; alias `cat` clarifié.
- [ ] Toute la chaîne des parents est contrôlée au diagnostic, y compris les dépôts Git.
- [ ] Révisions Oh My Zsh et plugins figées dans `config/plugins-lock.tsv` après validation VM.
- [ ] Mise à jour des casks cœurs possible et périmètre du profil `complet` clarifié.
- [x] Documentation consolidée le 31/12/2026 : documents obsolètes archivés dans `docs/archive/`, éléments utiles reportés dans `validation-mac-jetable.md`, README à jour.
- [ ] Libellé CI « 36 cas » corrigé en 37 cas (avec R2).
- [ ] `t03` ne passe plus sans validation TOML réelle ; résultat CI tracé dans la doc.
- [ ] Validation VM effectuée et documentée ; sauvegarde et terminal de secours prêts avant le Mac principal.

---

## 6. Limites de cette revue

- Revue **statique uniquement**, réalisée le 31 décembre 2026 sur le commit `6e811ef`. Aucun test fonctionnel, aucune installation et aucune modification du système n'ont été effectués.
- Les constats sur la CI proviennent de l'API GitHub consultée en lecture seule à cette date.
- ShellCheck et `tomllib` n'étant pas disponibles sur le Mac courant, ils n'ont pas pu être exécutés localement ; les recommandations R1, R2 et R11 visent précisément à couvrir ces vérifications en CI.
- Les numéros de ligne cités correspondent au commit `6e811ef` et peuvent évoluer après application des correctifs.
- La revue a créé ce document ; la consolidation documentaire du 31 décembre 2026 a ensuite archivé quatre anciens documents et mis à jour le README et `validation-mac-jetable.md`. L'ensemble n'a été ni commité ni poussé.
