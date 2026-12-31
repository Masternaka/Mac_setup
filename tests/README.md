# Tests automatisés (environnement jetable uniquement)

Le script [`tests/run-tests.sh`](run-tests.sh) regroupe les tests couvrant la validation statique, la simulation, l'installation, la protection de `~/.zshrc`, Homebrew, Git, les sauvegardes, le retour arrière, les verrous, les permissions et les codes de sortie.

La validation des fichiers TOML exige Python 3.11 ou supérieur. La CI utilise Python 3.12 et se déclenche sur les pushes et les demandes de fusion vers `main`, ainsi que manuellement.

## Garde-fous de sécurité

- Le script **refuse de s'exécuter** sans la variable d'environnement explicite `MAC_SETUP_ALLOW_DISPOSABLE_TESTS=1`.
- Chaque test s'exécute dans un dossier temporaire isolé (`FAKE_HOME` créé via `mktemp -d`), sans jamais toucher au `$HOME` réel.
- Les commandes `brew`, `git` et `ya` sont remplacées par des bouchons simulés dans un `PATH` isolé : aucun logiciel n'est installé et aucun téléchargement réseau n'est effectué.

## Lancement dans un environnement macOS jetable (VM ou CI)

```bash
MAC_SETUP_ALLOW_DISPOSABLE_TESTS=1 bash tests/run-tests.sh
```

> **Ne pas lancer sur un Mac de production** si tu souhaites respecter strictement le principe de validation en environnement jetable (VM macOS ou runner GitHub Actions).
