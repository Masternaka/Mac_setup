# Recommandations après la revue des correctifs

> **Document historique — archivé le 31 décembre 2026.**
> Ce document n'est plus maintenu et son contenu peut être obsolète. Les six correctifs ont été appliqués et la PR #1 fusionnée le 27 décembre 2026 (`68c5f62`). Voir [`deepseek-review-2026-12-31.md`](../deepseek-review-2026-12-31.md) pour le plan d'action actuel.

Cette revue statique a relevé six points à corriger. **Les six correctifs ainsi que les six tests correspondants (`t31` à `t36` dans [`tests/run-tests.sh`](../../tests/run-tests.sh)) ont été appliqués dans le dépôt.** Les scénarios ci-dessous restent à exécuter sur un [Mac jetable](../validation-mac-jetable.md) ou via GitHub Actions.

## Priorité haute

### 1. Protéger le verrou pendant sa création — *Appliqué*

Dans [verrou.inc](../../scripts/lib/verrou.inc), le premier processus créait le répertoire du verrou, puis écrivait son PID dans `owner`. Entre ces deux opérations, un second processus pouvait considérer le verrou comme abandonné et le supprimer.

**Correctif appliqué.** Écriture atomique de `owner` via fichier temporaire + `mv`. Si `owner` est absent ou incomplet, le second processus attend brièvement puis relit ; si le propriétaire reste inconnu, il s'arrête avec le code `4` en conservant le verrou. La reprise d'un verrou abandonné est sérialisée via un verrou de reprise atomique (`.mac-setup.lock.reprise`) avec revérification du PID.

**Vérification (`t31`).** Verrou créé sans `owner` (code `4` et verrou conservé), puis reprise concurrente par deux processus d'un verrou abandonné (un seul succès `0`, l'autre refusé avec le code `4`).

### 2. Demander la décision sur le fichier Zsh avant les installations — *Appliqué*

Dans [setup-shell.sh](../../scripts/setup-shell.sh), Homebrew, Git et Yazi intervenaient avant le déploiement des configurations, si bien que le choix « Annuler toute l’opération » arrivait après des modifications déjà réalisées.

**Correctif appliqué.** Pour les profils déployant les configurations (`DO_CONFIGS=1`), la fonction `preparer_decision_zshrc` demande la décision après le diagnostic et avant les étapes Homebrew/Git/Yazi, puis mémorise la décision et l'empreinte SHA-256 de `~/.zshrc`. Si le fichier change entre la décision et la copie, le remplacement est interrompu.

**Vérification (`t32`).** Avec un `~/.zshrc` personnalisé et le profil `terminal`, choisir « Annuler » renvoie le code `5` sans aucune installation, clonage ni modification ; une modification concurrente de `~/.zshrc` entre décision et déploiement interrompt le remplacement.

## Priorité moyenne

### 3. Distinguer les sessions d’installation des sauvegardes restaurables — *Appliqué*

[setup-shell.sh](../../scripts/setup-shell.sh) créait un dossier `shell-*` même lorsqu'aucune configuration ne changeait, ce qui amenait [rollback-shell.sh](../../rollback/rollback-shell.sh) à sélectionner ce manifeste vide par défaut.

**Correctif appliqué.** Les sessions terminées sans changement de configuration sont explicitement marquées (`session-sans-config` + manifeste v2 vide scellé par `manifest.sha256`), conservées dans l'historique, signalées dans `--list` et ignorées lors de la sélection automatique. Toute sauvegarde incomplète ou corrompue reste immédiatement signalée sans repli silencieux vers une version antérieure.

**Vérification (`t33`).** Deux installations `terminal` suivies d'une installation `ia` : `--list` distingue les trois dossiers, `--verify` sélectionne la sauvegarde de la première installation, et l'ajout d'une sauvegarde plus récente incomplète fait échouer `--verify`.

### 4. Respecter la sélection des applications sans les outils CLI — *Appliqué*

Dans [setup-shell.sh](../../scripts/setup-shell.sh), choisir uniquement Ghostty et la police faisait parcourir aussi les 16 formules CLI de `config/Brewfile` dans [homebrew.inc](../../scripts/lib/homebrew.inc).

**Correctif appliqué.** `traiter_brewfile` accepte désormais deux paramètres indépendants (`inclure_formules` et `inclure_casks`) et n'examine que les catégories activées.

**Vérification (`t34`).** Les quatre combinaisons (`0/0`, `1/0`, `0/1`, `1/1`) sont vérifiées ; avec les casks seuls en profil personnalisé, seuls `ghostty` et `font-jetbrains-mono-nerd-font` figurent dans le plan.

### 5. Vérifier les permissions lors de la restauration — *Appliqué*

[rollback-shell.sh](../../rollback/rollback-shell.sh) ne comparait que l'empreinte du contenu et ignorait les échecs de `chmod`.

**Correctif appliqué.** Pour les fichiers ordinaires (liens symboliques exclus) dont le manifeste v2 contient un mode octal valide, les permissions sont comparées même lorsque le contenu est identique. Tout écart est signalé et corrigé après confirmation (`RESTAURER`) sans réécrire le fichier. Le mode obtenu après `chmod` est revérifié et tout échec fait échouer la restauration.

**Vérification (`t35`).** Fichier sauvegardé en `600` puis passé en `644` sans changer son contenu : la simulation signale l'écart, la restauration rétablit `600` en conservant contenu et inode, et un échec simulé de `chmod` renvoie un code d'erreur.

## Priorité faible

### 6. Faire échouer la validation si ShellCheck détecte une erreur — *Appliqué*

Dans [ci-macos.yml](../../.github/workflows/ci-macos.yml), `|| true` neutralisait les erreurs ShellCheck et les bibliothèques `.inc` n'étaient pas incluses directement.

**Correctif appliqué.** Suppression de `|| true`, installation de `shellcheck` si absent sur le runner CI (avec échec explicite s'il reste indisponible), ajout des directives `# shellcheck source=...` et inclusion de `scripts/formules.inc`, `scripts/sauvegarde.inc` et `scripts/lib/*.inc` dans l'étape ShellCheck.

**Vérification (`t36` et CI).** Vérification statique de la configuration CI dans `t36` et exécution réelle de ShellCheck lors du workflow GitHub Actions.

## État des vérifications

La syntaxe des scripts Bash et de `config/zshrc`, le format des trois Brewfiles et `git diff --check` sont vérifiés localement en lecture seule. ShellCheck et le module Python `tomllib` restant absents sur le Mac courant, la [suite de 36 tests](../../tests/README.md) et l'analyse ShellCheck complète restent à exécuter sur un environnement macOS jetable ou via GitHub Actions.
