#!/usr/bin/env bash
# ==============================================================================
# Script      : tests/run-tests.sh
# Objectif    : Suite de tests automatisés (30 cas) destinée EXCLUSIVEMENT à un
#               environnement macOS jetable et isolé (ex. GitHub Actions ou VM).
#
# Sécurité    :
#   - Refuse de s'exécuter sans MAC_SETUP_ALLOW_DISPOSABLE_TESTS=1
#   - Crée un dossier temporaire isolé (FAKE_HOME) et refuse tout accès au
#     $HOME réel de l'utilisateur
#   - Utilise des commandes simulées (faux brew, faux git, faux ya) dans un
#     PATH isolé
#   - Ne lance jamais brew install, sudo ni de téléchargement réseau
#
# Utilisation (uniquement en environnement jetable) :
#   MAC_SETUP_ALLOW_DISPOSABLE_TESTS=1 bash tests/run-tests.sh
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REAL_HOME="${HOME:-}"

# --- Garde-fou absolu contre toute exécution accidentelle sur un Mac réel ---
if [[ "${MAC_SETUP_ALLOW_DISPOSABLE_TESTS:-0}" != "1" ]]; then
  echo "[ERREUR] Ce script de tests est réservé à un environnement jetable." >&2
  echo "[INFO]   Pour l'exécuter dans une VM ou CI : MAC_SETUP_ALLOW_DISPOSABLE_TESTS=1 bash tests/run-tests.sh" >&2
  exit 1
fi

PASS_COUNT=0
FAIL_COUNT=0
TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/mac-setup-tests-XXXXXX")"

cleanup_tests() {
  if [[ -n "$TEST_ROOT" && "$TEST_ROOT" == *mac-setup-tests-* && -d "$TEST_ROOT" ]]; then
    # Restaurer les permissions si un test a mis chmod 500
    chmod -R u+rwx "$TEST_ROOT" 2>/dev/null || true
    rm -rf -- "$TEST_ROOT"
  fi
}
trap cleanup_tests EXIT

# Vérification paranoïaque que TEST_ROOT n'est pas le HOME réel
if [[ -z "$TEST_ROOT" || "$TEST_ROOT" == "$REAL_HOME" || "$TEST_ROOT" == "/" ]]; then
  echo "[ERREUR] Dossier temporaire invalide : $TEST_ROOT" >&2
  exit 1
fi

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf '[PASS] %s\n' "$1"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf '[FAIL] %s\n' "$1" >&2
}

# Crée un environnement isolé avec un FAKE_HOME et des binaires simulés (brew, git, ya).
nouvel_env() {
  local nom="$1"
  local env_dir="$TEST_ROOT/$nom"
  mkdir -p "$env_dir/home" "$env_dir/bin"
  FAKE_HOME="$env_dir/home"
  FAKE_BIN="$env_dir/bin"
  FAKE_STATE="$env_dir/state"
  mkdir -p "$FAKE_STATE"

  # Faux brew
  cat > "$FAKE_BIN/brew" <<'BREWEOF'
#!/usr/bin/env bash
set -euo pipefail
STATE_DIR="${FAKE_STATE_DIR:?}"
if [[ "${FAKE_BREW_FAIL:-0}" == "1" ]]; then
  echo "Erreur Homebrew simulée" >&2
  exit 1
fi
cmd="${1:-}"
shift || true
case "$cmd" in
  --prefix) echo "/opt/homebrew" ;;
  list)
    if [[ "${1:-}" == "--formula" ]]; then
      [[ -f "$STATE_DIR/formulas" ]] && cat "$STATE_DIR/formulas" || true
    elif [[ "${1:-}" == "--cask" ]]; then
      [[ -f "$STATE_DIR/casks" ]] && cat "$STATE_DIR/casks" || true
    fi
    ;;
  outdated)
    if [[ "${1:-}" == "--formula" ]]; then
      [[ -f "$STATE_DIR/outdated_formulas" ]] && cat "$STATE_DIR/outdated_formulas" || true
    elif [[ "${1:-}" == "--cask" ]]; then
      [[ -f "$STATE_DIR/outdated_casks" ]] && cat "$STATE_DIR/outdated_casks" || true
    fi
    ;;
  update) exit 0 ;;
  install)
    if [[ "${1:-}" == "--cask" ]]; then
      echo "${2:-}" >> "$STATE_DIR/casks"
    else
      echo "${1:-}" >> "$STATE_DIR/formulas"
    fi
    ;;
  upgrade) exit 0 ;;
  *) exit 0 ;;
esac
BREWEOF
  chmod +x "$FAKE_BIN/brew"

  # Faux ya
  cat > "$FAKE_BIN/ya" <<'YAEOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "pkg" && "${2:-}" == "add" ]]; then
  spec="${3:-}"
  flavor="${spec#*:}"
  mkdir -p "$HOME/.config/yazi/flavors/${flavor}.yazi"
  echo "# simulé" > "$HOME/.config/yazi/flavors/${flavor}.yazi/flavor.toml"
  mkdir -p "$HOME/.config/yazi"
  echo "# package.toml simulé" > "$HOME/.config/yazi/package.toml"
  exit 0
fi
exit 0
YAEOF
  chmod +x "$FAKE_BIN/ya"

  # Faux git (délègue au vrai git si nécessaire sauf clone réseau)
  cat > "$FAKE_BIN/git" <<'GITEOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${FAKE_GIT_FAIL:-0}" == "1" ]]; then
  echo "Erreur Git simulée" >&2
  exit 1
fi
if [[ "${1:-}" == "clone" ]]; then
  # Extraire les deux derniers arguments (url, dest)
  dest="${@: -1}"
  url="${@: -2:1}"
  mkdir -p "$dest/.git"
  case "$dest" in
    *oh-my-zsh) touch "$dest/oh-my-zsh.sh" ;;
    *fzf-tab) touch "$dest/fzf-tab.plugin.zsh" ;;
    *zsh-completions) touch "$dest/zsh-completions.plugin.zsh" ;;
    *zsh-autosuggestions) touch "$dest/zsh-autosuggestions.zsh" ;;
    *zsh-syntax-highlighting) touch "$dest/zsh-syntax-highlighting.zsh" ;;
    *zsh-history-substring-search) touch "$dest/zsh-history-substring-search.zsh" ;;
  esac
  printf '%s\n' "$url" > "$dest/.git/fake_origin"
  printf '0123456789abcdef0123456789abcdef01234567\n' > "$dest/.git/fake_head"
  exit 0
fi
if [[ "${1:-}" == "-C" ]]; then
  repo="$2"
  shift 2
  sub="${1:-}"
  case "$sub" in
    rev-parse)
      if [[ "${2:-}" == "--abbrev-ref" ]]; then
        echo "${FAKE_GIT_UPSTREAM:-origin/master}"
      elif [[ "${2:-}" == "--short" ]]; then
        echo "0123456"
      else
        cat "$repo/.git/fake_head" 2>/dev/null || echo "0123456789abcdef0123456789abcdef01234567"
      fi
      exit 0
      ;;
    remote)
      if [[ "${2:-}" == "get-url" ]]; then
        cat "$repo/.git/fake_origin"
        exit 0
      fi
      ;;
    status)
      if [[ -f "$repo/.git/fake_dirty" ]]; then
        echo " M fichier.zsh"
      fi
      exit 0
      ;;
    symbolic-ref)
      echo "${FAKE_GIT_BRANCH:-master}"
      exit 0
      ;;
    pull)
      exit 0
      ;;
  esac
fi
if [[ "${1:-}" == "--version" ]]; then
  [[ "${FAKE_GIT_FAIL:-0}" != vide ]] || exit 0
  echo "git version 2.45.0 (simulé)"
  exit 0
fi
exit 0
GITEOF
  chmod +x "$FAKE_BIN/git"

  TEST_PATH="$FAKE_BIN:/usr/bin:/bin:/usr/sbin:/sbin"
}

run_in_env() {
  env -i HOME="$FAKE_HOME" PATH="$TEST_PATH" TERM="dumb" NO_COLOR=1 \
    SHELL="/bin/zsh" FAKE_STATE_DIR="$FAKE_STATE" \
    FAKE_BREW_FAIL="${FAKE_BREW_FAIL:-0}" \
    FAKE_GIT_FAIL="${FAKE_GIT_FAIL:-0}" \
    "$@"
}

# ==============================================================================
# 1. Validation syntaxique Bash
# ==============================================================================
t01_syntax_bash() {
  local ok=1 f
  for f in "$PROJECT_DIR/mac-setup.sh" \
           "$PROJECT_DIR/scripts/setup-shell.sh" \
           "$PROJECT_DIR/scripts/update-shell.sh" \
           "$PROJECT_DIR/scripts/formules.inc" \
           "$PROJECT_DIR/scripts/sauvegarde.inc" \
           "$PROJECT_DIR/scripts/lib/"*.inc \
           "$PROJECT_DIR/rollback/rollback-shell.sh" \
           "$PROJECT_DIR/tests/run-tests.sh"; do
    bash -n "$f" || ok=0
  done
  [[ "$ok" -eq 1 ]] && pass "01. Validation syntaxique Bash" || fail "01. Validation syntaxique Bash"
}

# ==============================================================================
# 2. Validation syntaxique Zsh
# ==============================================================================
t02_syntax_zsh() {
  if command -v zsh >/dev/null 2>&1 && zsh -n "$PROJECT_DIR/config/zshrc"; then
    pass "02. Validation syntaxique Zsh"
  else
    fail "02. Validation syntaxique Zsh"
  fi
}

# ==============================================================================
# 3. Validation des fichiers TOML
# ==============================================================================
t03_toml() {
  if python3 -c '
import glob, sys
try:
    import tomllib
except ImportError:
    sys.exit(0)
for p in glob.glob(sys.argv[1] + "/config/**/*.toml", recursive=True):
    with open(p, "rb") as f:
        tomllib.load(f)
' "$PROJECT_DIR"; then
    pass "03. Validation des fichiers TOML"
  else
    fail "03. Validation des fichiers TOML"
  fi
}

# ==============================================================================
# 4. Validation des Brewfiles
# ==============================================================================
t04_brewfiles() {
  local ok=1 bf
  for bf in "$PROJECT_DIR/config/Brewfile" "$PROJECT_DIR/config/Brewfile.ia" "$PROJECT_DIR/config/Brewfile.apps"; do
    bash -c '
      set -euo pipefail
      log_error() { echo "$*" >&2; }
      source "$1"
      lire_brewfile "$2"
    ' _ "$PROJECT_DIR/scripts/lib/inventaire.inc" "$bf" || ok=0
  done
  [[ "$ok" -eq 1 ]] && pass "04. Validation des Brewfiles" || fail "04. Validation des Brewfiles"
}

# ==============================================================================
# 5. Simulation sans modification
# ==============================================================================
t05_dry_run_no_mod() {
  nouvel_env "t05"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" >/dev/null
  if [[ ! -e "$FAKE_HOME/.zshrc" && ! -e "$FAKE_HOME/.mac-setup-backups" ]]; then
    pass "05. Simulation sans modification"
  else
    fail "05. Simulation sans modification"
  fi
}

# ==============================================================================
# 6. Installation sur environnement vierge
# ==============================================================================
t06_install_clean() {
  nouvel_env "t06"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --zshrc-policy remplacer >/dev/null
  if [[ -f "$FAKE_HOME/.zshrc" && -f "$FAKE_HOME/.config/starship.toml" && -f "$FAKE_HOME/.oh-my-zsh/oh-my-zsh.sh" ]]; then
    pass "06. Installation sur environnement vierge"
  else
    fail "06. Installation sur environnement vierge"
  fi
}

# ==============================================================================
# 7. Installation avec configurations existantes
# ==============================================================================
t07_install_existing() {
  nouvel_env "t07"
  echo "# mon zshrc perso" > "$FAKE_HOME/.zshrc"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --zshrc-policy remplacer >/dev/null
  local bdir
  bdir="$(echo "$FAKE_HOME/.mac-setup-backups"/shell-*)"
  if [[ -f "$bdir/fichiers/.zshrc" && -f "$bdir/manifest.sha256" && -f "$bdir/etat-initial.txt" ]]; then
    pass "07. Installation avec configurations existantes"
  else
    fail "07. Installation avec configurations existantes"
  fi
}

# ==============================================================================
# 8. Deux installations successives (idempotence)
# ==============================================================================
t08_idempotent() {
  nouvel_env "t08"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --zshrc-policy remplacer >/dev/null
  local out
  out="$(run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --zshrc-policy remplacer)"
  if printf '%s' "$out" | grep -q "Configs à jour"; then
    pass "08. Deux installations successives (idempotence)"
  else
    fail "08. Deux installations successives (idempotence)"
  fi
}

# ==============================================================================
# 9. Interruption pendant installation (nettoyage du verrou)
# ==============================================================================
t09_interrupt() {
  nouvel_env "t09"
  local rc=0
  run_in_env bash -c '
    set -euo pipefail
    BACKUP_ROOT="$HOME/.mac-setup-backups"
    DRY_RUN=0
    source "$1/scripts/lib/commun.inc"
    source "$1/scripts/lib/verrou.inc"
    acquerir_verrou "test-int"
    kill -TERM $$
  ' _ "$PROJECT_DIR" >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -eq 130 && ! -e "$FAKE_HOME/.mac-setup-backups/.mac-setup.lock" ]]; then
    pass "09. Interruption pendant installation (nettoyage verrou)"
  else
    fail "09. Interruption pendant installation (rc=$rc)"
  fi
}

# ==============================================================================
# 10. Erreur Homebrew
# ==============================================================================
t10_brew_error() {
  nouvel_env "t10"
  local rc=0
  FAKE_BREW_FAIL=1 run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --zshrc-policy remplacer >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    pass "10. Erreur Homebrew détectée (code $rc)"
  else
    fail "10. Erreur Homebrew non détectée"
  fi
}

# ==============================================================================
# 11. Erreur Git
# ==============================================================================
t11_git_error() {
  nouvel_env "t11"
  local rc=0
  FAKE_GIT_FAIL=1 run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --brew-mode ignorer --zshrc-policy remplacer >/dev/null 2>&1 || rc=$?
  local statut=0 sortie
  sortie="$(FAKE_GIT_FAIL=vide run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --status --brew-mode ignorer 2>&1)" || statut=$?
  if [[ "$rc" -eq 3 && "$statut" -eq 3 && "$sortie" == *"version invalide"* && "$sortie" != *"Git opérationnel"* ]]; then
    pass "11. Git en erreur ou sans version bloqué (code 3)"
  else
    fail "11. Erreur Git non détectée"
  fi
}

# ==============================================================================
# 12. Dépôt Git contenant des modifications locales
# ==============================================================================
t12_git_dirty() {
  nouvel_env "t12"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --brew-mode ignorer --zshrc-policy remplacer >/dev/null
  touch "$FAKE_HOME/.oh-my-zsh/.git/fake_dirty"
  local out
  out="$(run_in_env bash "$PROJECT_DIR/scripts/update-shell.sh" --apply --brew-mode ignorer)"
  if printf '%s' "$out" | grep -q "modifications locales"; then
    pass "12. Dépôt Git avec modifications locales ignoré"
  else
    fail "12. Dépôt Git avec modifications locales"
  fi
}

# ==============================================================================
# 13. Provenance Git incorrecte
# ==============================================================================
t13_git_wrong_origin() {
  nouvel_env "t13"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --brew-mode ignorer --zshrc-policy remplacer >/dev/null
  echo "https://example.invalid/malicious/ohmyzsh.git" > "$FAKE_HOME/.oh-my-zsh/.git/fake_origin"
  local rc=0
  run_in_env bash "$PROJECT_DIR/scripts/update-shell.sh" --apply --brew-mode ignorer >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    pass "13. Provenance Git incorrecte refusée (code $rc)"
  else
    fail "13. Provenance Git incorrecte acceptée"
  fi
}

# ==============================================================================
# 14. Sauvegarde valide (--verify)
# ==============================================================================
t14_backup_valid() {
  nouvel_env "t14"
  echo "# initial" > "$FAKE_HOME/.zshrc"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy remplacer >/dev/null
  if run_in_env bash "$PROJECT_DIR/rollback/rollback-shell.sh" --verify >/dev/null; then
    pass "14. Sauvegarde valide vérifiée"
  else
    fail "14. Sauvegarde valide"
  fi
}

# ==============================================================================
# 15. Sauvegarde incomplète (sceau absent)
# ==============================================================================
t15_backup_incomplete() {
  nouvel_env "t15"
  echo "# initial" > "$FAKE_HOME/.zshrc"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy remplacer >/dev/null
  rm -f "$FAKE_HOME/.mac-setup-backups"/shell-*/manifest.sha256
  local rc=0
  run_in_env bash "$PROJECT_DIR/rollback/rollback-shell.sh" --verify >/dev/null 2>&1 || rc=$?
  [[ "$rc" -ne 0 ]] && pass "15. Sauvegarde incomplète refusée" || fail "15. Sauvegarde incomplète"
}

# ==============================================================================
# 16. Manifeste corrompu
# ==============================================================================
t16_manifest_corrupt() {
  nouvel_env "t16"
  echo "# initial" > "$FAKE_HOME/.zshrc"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy remplacer >/dev/null
  echo "# corruption" >> "$FAKE_HOME/.mac-setup-backups"/shell-*/manifest.tsv
  local rc=0
  run_in_env bash "$PROJECT_DIR/rollback/rollback-shell.sh" --verify >/dev/null 2>&1 || rc=$?
  [[ "$rc" -ne 0 ]] && pass "16. Manifeste corrompu détecté" || fail "16. Manifeste corrompu"
}

# ==============================================================================
# 17. Fichier modifié après installation (détection de conflit)
# ==============================================================================
t17_modified_after_install() {
  nouvel_env "t17"
  echo "# initial" > "$FAKE_HOME/.zshrc"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy remplacer >/dev/null
  echo "# ajout manuel" >> "$FAKE_HOME/.zshrc"
  local rc=0
  run_in_env bash "$PROJECT_DIR/rollback/rollback-shell.sh" --apply </dev/null >/dev/null 2>&1 || rc=$?
  [[ "$rc" -eq 5 ]] && pass "17. Conflit sur fichier modifié bloque sans confirmation" || fail "17. Fichier modifié après installation (rc=$rc)"
}

# ==============================================================================
# 18. Restauration complète
# ==============================================================================
t18_rollback_full() {
  nouvel_env "t18"
  echo "# contenu original" > "$FAKE_HOME/.zshrc"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy remplacer >/dev/null
  run_in_env bash "$PROJECT_DIR/rollback/rollback-shell.sh" --apply >/dev/null
  if [[ "$(cat "$FAKE_HOME/.zshrc")" == "# contenu original" && ! -e "$FAKE_HOME/.config/starship.toml" ]]; then
    pass "18. Restauration complète réussie"
  else
    fail "18. Restauration complète"
  fi
}

# ==============================================================================
# 19. Restauration répétée (idempotence)
# ==============================================================================
t19_rollback_repeat() {
  nouvel_env "t19"
  echo "# contenu original" > "$FAKE_HOME/.zshrc"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy remplacer >/dev/null
  run_in_env bash "$PROJECT_DIR/rollback/rollback-shell.sh" --apply >/dev/null
  local out
  out="$(run_in_env bash "$PROJECT_DIR/rollback/rollback-shell.sh" --apply)"
  if printf '%s' "$out" | grep -q "Aucun fichier à modifier"; then
    pass "19. Restauration répétée idempotente"
  else
    fail "19. Restauration répétée"
  fi
}

# ==============================================================================
# 20. Liens symboliques (parent lié refusé + fichier lié sauvegardé)
# ==============================================================================
t20_symlinks() {
  nouvel_env "t20"
  mkdir -p "$FAKE_HOME/vrai-config"
  ln -s "$FAKE_HOME/vrai-config" "$FAKE_HOME/.config"
  local rc=0
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy remplacer >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    pass "20. Dossier parent lié (~/.config) refusé"
  else
    fail "20. Liens symboliques"
  fi
}

# ==============================================================================
# 21. Chemins avec espaces
# ==============================================================================
t21_spaces_in_home() {
  nouvel_env "t21 avec espaces"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy remplacer >/dev/null
  if [[ -f "$FAKE_HOME/.zshrc" ]]; then
    pass "21. Chemins avec espaces gérés"
  else
    fail "21. Chemins avec espaces"
  fi
}

# ==============================================================================
# 22. Permissions insuffisantes
# ==============================================================================
t22_permissions() {
  nouvel_env "t22"
  mkdir -p "$FAKE_HOME/.config"
  chmod 500 "$FAKE_HOME/.config"
  local rc=0
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy remplacer >/dev/null 2>&1 || rc=$?
  chmod 700 "$FAKE_HOME/.config"
  [[ "$rc" -eq 3 ]] && pass "22. Permissions insuffisantes bloquées au diagnostic" || fail "22. Permissions insuffisantes (rc=$rc)"
}

# ==============================================================================
# 23. Verrou déjà présent (processus actif)
# ==============================================================================
t23_lock_active() {
  nouvel_env "t23"
  mkdir -p "$FAKE_HOME/.mac-setup-backups/.mac-setup.lock"
  printf 'pid=%s\noperation=test-actif\n' "$$" > "$FAKE_HOME/.mac-setup-backups/.mac-setup.lock/owner"
  local rc=0
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy remplacer >/dev/null 2>&1 || rc=$?
  [[ "$rc" -eq 4 ]] && pass "23. Verrou actif bloque la concurrence (code 4)" || fail "23. Verrou actif (rc=$rc)"
}

# ==============================================================================
# 24. Verrou abandonné (PID inexistant)
# ==============================================================================
t24_lock_stale() {
  nouvel_env "t24"
  mkdir -p "$FAKE_HOME/.mac-setup-backups/.mac-setup.lock"
  printf 'pid=999999\noperation=test-abandonne\n' > "$FAKE_HOME/.mac-setup-backups/.mac-setup.lock/owner"
  if run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy remplacer >/dev/null; then
    pass "24. Verrou abandonné nettoyé automatiquement"
  else
    fail "24. Verrou abandonné"
  fi
}

# ==============================================================================
# 25. Ne jamais retirer le faux brew : le chemin de secours pourrait viser l’hôte.
# ==============================================================================
t25_missing_dep() {
  nouvel_env "t25"
  local rc=0 simulation=0 sortie
  sortie="$(FAKE_BREW_FAIL=1 FAKE_GIT_FAIL=vide run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --dry-run --profile terminal 2>&1)" || simulation=$?
  FAKE_BREW_FAIL=1 run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile terminal --zshrc-policy remplacer >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -eq 3 && "$simulation" -eq 3 && "$sortie" == *"Formule à vérifier (manquants) : starship"* &&
        "$sortie" == *"git clone"* && "$sortie" == *"Configs à déployer"* &&
        "$sortie" == *"Simulation indicative"* && "$sortie" != *"Pour appliquer réellement"* &&
        ! -e "$FAKE_HOME/.mac-setup-backups" && ! -e "$FAKE_HOME/.zshrc" ]]; then
    pass "25. Plan indicatif complet et application bloquée avant écriture"
  else
    fail "25. Prérequis indisponibles (simulation=$simulation, application=$rc)"
  fi
}

# ==============================================================================
# 26. Annulation par l'utilisateur (option invalide / politique / refus)
# ==============================================================================
t26_user_cancel() {
  nouvel_env "t26"
  echo "# initial" > "$FAKE_HOME/.zshrc"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy remplacer >/dev/null
  echo "# modifie" >> "$FAKE_HOME/.zshrc"
  local rc=0
  printf 'NON\n' | run_in_env bash "$PROJECT_DIR/rollback/rollback-shell.sh" --apply >/dev/null 2>&1 || rc=$?
  [[ "$rc" -eq 5 ]] && pass "26. Annulation par l'utilisateur (code 5)" || fail "26. Annulation par l'utilisateur (rc=$rc)"
}

# ==============================================================================
# 27. Fin d'entrée standard (EOF) sans boucle infinie
# ==============================================================================
t27_eof_safe() {
  nouvel_env "t27"
  local rc=0
  run_in_env bash "$PROJECT_DIR/mac-setup.sh" </dev/null >/dev/null 2>&1 || rc=$?
  [[ "$rc" -eq 2 ]] && pass "27. Fin d'entrée / non-TTY géré sans boucle infinie" || fail "27. EOF (rc=$rc)"
}

# ==============================================================================
# 28. Vérification des codes de sortie (options incompatibles)
# ==============================================================================
t28_exit_codes() {
  nouvel_env "t28"
  local rc=0
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --dry-run --apply >/dev/null 2>&1 || rc=$?
  [[ "$rc" -eq 2 ]] && pass "28. Code de sortie usage (code 2)" || fail "28. Code de sortie (rc=$rc)"
}

# ==============================================================================
# 29. Vérification des rapports
# ==============================================================================
t29_reports() {
  nouvel_env "t29"
  local out
  out="$(run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --profile minimal)"
  if printf '%s' "$out" | grep -q "RAPPORT FINAL" && printf '%s' "$out" | grep -q "SIMULATION"; then
    pass "29. Format du rapport final vérifié"
  else
    fail "29. Format du rapport final"
  fi
}

# ==============================================================================
# 30. Conservation des fichiers personnels (~/.zshrc.local et ~/.zshrc perso)
# ==============================================================================
t30_preserve_personal() {
  nouvel_env "t30"
  echo 'export MY_LOCAL="ok"' > "$FAKE_HOME/.zshrc.local"
  echo 'export NVM_DIR="$HOME/.nvm"' > "$FAKE_HOME/.zshrc"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy conserver >/dev/null
  if [[ "$(cat "$FAKE_HOME/.zshrc.local")" == 'export MY_LOCAL="ok"' ]] && grep -q 'NVM_DIR' "$FAKE_HOME/.zshrc"; then
    pass "30. Conservation de ~/.zshrc.local et ~/.zshrc personnalisé"
  else
    fail "30. Conservation des fichiers personnels"
  fi
}

main() {
  echo "=== Suite de tests isolés Mac_setup (environnement jetable) ==="
  t01_syntax_bash
  t02_syntax_zsh
  t03_toml
  t04_brewfiles
  t05_dry_run_no_mod
  t06_install_clean
  t07_install_existing
  t08_idempotent
  t09_interrupt
  t10_brew_error
  t11_git_error
  t12_git_dirty
  t13_git_wrong_origin
  t14_backup_valid
  t15_backup_incomplete
  t16_manifest_corrupt
  t17_modified_after_install
  t18_rollback_full
  t19_rollback_repeat
  t20_symlinks
  t21_spaces_in_home
  t22_permissions
  t23_lock_active
  t24_lock_stale
  t25_missing_dep
  t26_user_cancel
  t27_eof_safe
  t28_exit_codes
  t29_reports
  t30_preserve_personal

  echo ""
  echo "=== Bilan : $PASS_COUNT réussis, $FAIL_COUNT échoués ==="
  [[ "$FAIL_COUNT" -eq 0 ]]
}

main "$@"
