# Recommandations après la revue des correctifs

Cette revue statique relève six points à corriger. Les deux premiers sont prioritaires avant toute utilisation de `--apply`. Les scénarios ci-dessous restent à vérifier sur un [Mac jetable](validation-mac-jetable.md) avec des données fictives.

## Priorité haute

### 1. Protéger le verrou pendant sa création

Dans [verrou.inc](../scripts/lib/verrou.inc#L101), le premier processus crée le répertoire du verrou, puis écrit son PID dans le fichier `owner`. Entre ces deux opérations, un second processus peut considérer le verrou comme abandonné et le supprimer.

**Correction proposée.** Si le fichier `owner` est absent ou incomplet, attendre brièvement et le relire. Si le propriétaire reste inconnu, arrêter la seconde opération avec le code 4 et conserver le verrou. Protéger aussi la reprise d’un verrou abandonné pour que deux processus ne puissent pas le récupérer simultanément.

**Vérification.** Suspendre la première opération juste après la création du répertoire. Lancer la seconde, puis reprendre la première. Seule la première doit poursuivre les modifications. Répéter avec deux processus qui tentent de reprendre un verrou abandonné.

### 2. Demander la décision sur le fichier Zsh avant les installations

Dans [setup-shell.sh](../scripts/setup-shell.sh#L600), Homebrew, Git et Yazi interviennent avant le déploiement des configurations. Le choix [« Annuler toute l’opération »](../scripts/lib/zsh-protection.inc#L250) arrive donc après des changements qui resteront sur le Mac.

**Correction proposée.** Pour les profils qui déploient les configurations, demander la décision concernant `~/.zshrc` après le diagnostic et avant les installations. Mémoriser la décision et l’empreinte du fichier. Si le fichier change entre la décision et la copie, interrompre le remplacement.

**Vérification.** Avec un `~/.zshrc` personnalisé et le profil `terminal`, choisir « Annuler ». Vérifier le code de sortie 5, l’absence d’installation ou de clonage et la conservation des configurations.

## Priorité moyenne

### 3. Distinguer les sessions d’installation des sauvegardes restaurables

[setup-shell.sh](../scripts/setup-shell.sh#L596) crée un dossier de sauvegarde même si aucune configuration ne change. Le manifeste peut alors contenir uniquement son en-tête. [rollback-shell.sh](../rollback/rollback-shell.sh#L189) sélectionne par défaut le dernier dossier, puis [refuse le manifeste vide](../rollback/rollback-shell.sh#L334). Une sauvegarde antérieure valide devient ainsi moins facile à retrouver.

**Correction proposée.** Identifier explicitement les sessions terminées sans changement de configuration. Conserver leur historique, les signaler dans `--list` et les exclure de la sélection automatique. Si la dernière sauvegarde est incomplète ou corrompue, signaler l’erreur sans choisir silencieusement une version plus ancienne.

**Vérification.** Effectuer deux installations identiques, puis une installation avec le profil `ia`. Vérifier que `--list` distingue les trois sessions et que `--verify` sélectionne la sauvegarde contenant les configurations de la première installation.

### 4. Respecter la sélection des applications sans les outils CLI

Dans [setup-shell.sh](../scripts/setup-shell.sh#L369), le choix de Ghostty et de la police suffit à déclencher le traitement du Brewfile principal. [homebrew.inc](../scripts/lib/homebrew.inc#L161) parcourt alors aussi les 16 formules CLI, même si l’utilisateur les a refusées.

**Correction proposée.** Transmettre à `traiter_brewfile` deux choix indépendants pour les formules et les casks. N’examiner que les catégories retenues.

**Vérification.** Simuler les quatre combinaisons du profil personnalisé. Avec les casks seuls, seules les entrées `ghostty` et `font-jetbrains-mono-nerd-font` doivent apparaître dans le plan d’installation.

### 5. Vérifier les permissions lors de la restauration

[rollback-shell.sh](../rollback/rollback-shell.sh#L313) considère un fichier comme conforme dès que son empreinte correspond. Une modification des permissions passe donc inaperçue. Quand une copie a lieu, [un échec de chmod](../rollback/rollback-shell.sh#L383) est également ignoré.

**Correction proposée.** Pour les fichiers ordinaires dont le manifeste v2 indique un mode valide, comparer aussi les permissions. Signaler les écarts et prévoir leur correction après confirmation, sans réécrire le contenu identique. Vérifier le mode obtenu et signaler tout échec. Exclure les liens symboliques de cette opération.

**Vérification.** Sauvegarder un fichier en mode `600`, puis passer sa copie de travail en `644` sans modifier le contenu. La simulation doit indiquer l’écart. Après restauration, vérifier le retour à `600` et la conservation du contenu.

## Priorité faible

### 6. Faire échouer la validation si ShellCheck détecte une erreur

Dans [ci-macos.yml](../.github/workflows/ci-macos.yml#L29), le suffixe `|| true` neutralise le code de sortie de ShellCheck. Le contrôle est également ignoré si l’outil manque sur le runner.

**Correction proposée.** Retirer `|| true`, inclure les bibliothèques `.inc` dans l’analyse et rendre l’absence de ShellCheck explicite dans le bilan du workflow. Si le contrôle devient obligatoire, prévoir sa disponibilité sur le runner.

**Vérification.** Sur une branche de test, introduire un avertissement ShellCheck connu, vérifier que l’étape échoue, puis retirer l’avertissement et confirmer que l’étape réussit.

## État des vérifications

La syntaxe des 15 fichiers Bash et de `config/zshrc`, le format des trois Brewfiles et `git diff --check` ont été vérifiés sans erreur. ShellCheck et le module Python `tomllib` étaient absents. La [suite de 30 tests](../tests/README.md) n’a pas été exécutée sur le Mac courant. Ajouter les scénarios ci-dessus à la suite avant la validation finale en environnement jetable.
