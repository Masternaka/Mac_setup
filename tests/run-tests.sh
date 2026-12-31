#!/usr/bin/env bash
# ==============================================================================
# Script      : tests/run-tests.sh
# Objectif    : Suite de tests automatisés destinée EXCLUSIVEMENT à un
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
    # Uniquement le processus de setup explicitement désigné par t38.
    if [[ "$PPID" == "${TEST_SETUP_PID:-}" ]]; then
      kill -TERM "$PPID"
      exit 1
    fi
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
    checkout)
      [[ "${2:-}" == "--detach" && -n "${3:-}" ]] || exit 1
      printf '%s\n' "$3" > "$repo/.git/fake_head"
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
    MAC_SETUP_APPLICATIONS_DIR="$FAKE_STATE/Applications" \
    SHELL="/bin/zsh" FAKE_STATE_DIR="$FAKE_STATE" \
    FAKE_BREW_FAIL="${FAKE_BREW_FAIL:-0}" \
    FAKE_GIT_FAIL="${FAKE_GIT_FAIL:-0}" \
    "$@"
}

# Exécute une commande dans un pseudo-TTY isolé (pour les invites interactives).
# Les réponses successives sont séparées par '|'.
run_in_env_pty() {
  local reponses="$1"
  shift
  env -i HOME="$FAKE_HOME" PATH="$TEST_PATH" TERM="dumb" NO_COLOR=1 \
    MAC_SETUP_APPLICATIONS_DIR="$FAKE_STATE/Applications" \
    SHELL="/bin/zsh" FAKE_STATE_DIR="$FAKE_STATE" \
    FAKE_BREW_FAIL="${FAKE_BREW_FAIL:-0}" \
    FAKE_GIT_FAIL="${FAKE_GIT_FAIL:-0}" \
    /usr/bin/python3 -c '
import os, pty, select, sys, time

reponses = sys.argv[1].split("|") if sys.argv[1] else []
cmd = sys.argv[2:]
pid, fd = pty.fork()
if pid == 0:
    os.execvp(cmd[0], cmd)

idx = 0
buf = b""
deadline = time.time() + 15.0
while time.time() < deadline:
    r, _, _ = select.select([fd], [], [], 0.05)
    if r:
        try:
            chunk = os.read(fd, 4096)
        except OSError:
            break
        if not chunk:
            break
        os.write(1, chunk)
        buf += chunk
    else:
        wpid, status = os.waitpid(pid, os.WNOHANG)
        if wpid == pid:
            try:
                while True:
                    chunk = os.read(fd, 4096)
                    if not chunk:
                        break
                    os.write(1, chunk)
            except OSError:
                pass
            os.close(fd)
            sys.exit(os.WEXITSTATUS(status) if os.WIFEXITED(status) else 1)
        if idx < len(reponses) and buf.rstrip(b"\r").endswith(b": "):
            os.write(fd, (reponses[idx] + "\n").encode("utf-8"))
            idx += 1
            buf = b""

try:
    os.close(fd)
except OSError:
    pass
_, status = os.waitpid(pid, 0)
sys.exit(os.WEXITSTATUS(status) if os.WIFEXITED(status) else 1)
' "$reponses" "$@"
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
  if [[ "$ok" -eq 1 ]]; then
    pass "01. Validation syntaxique Bash"
  else
    fail "01. Validation syntaxique Bash"
  fi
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
    sys.exit("Validation TOML impossible. Python 3.11 ou supérieur requis.")
files = glob.glob(sys.argv[1] + "/config/**/*.toml", recursive=True)
if not files:
    sys.exit("Aucun fichier TOML à valider.")
for p in files:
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
  if [[ "$ok" -eq 1 ]]; then
    pass "04. Validation des Brewfiles"
  else
    fail "04. Validation des Brewfiles"
  fi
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
  if grep -q "Configs à jour" <<< "$out"; then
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
  # shellcheck disable=SC2016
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
  if grep -q "modifications locales" <<< "$out"; then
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
  if [[ "$rc" -ne 0 ]]; then
    pass "15. Sauvegarde incomplète refusée"
  else
    fail "15. Sauvegarde incomplète"
  fi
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
  if [[ "$rc" -ne 0 ]]; then
    pass "16. Manifeste corrompu détecté"
  else
    fail "16. Manifeste corrompu"
  fi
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
  if [[ "$rc" -eq 5 ]]; then
    pass "17. Conflit sur fichier modifié bloque sans confirmation"
  else
    fail "17. Fichier modifié après installation (rc=$rc)"
  fi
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
  if grep -q "Aucun fichier à modifier" <<< "$out"; then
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
  if [[ "$rc" -eq 3 ]]; then
    pass "22. Permissions insuffisantes bloquées au diagnostic"
  else
    fail "22. Permissions insuffisantes (rc=$rc)"
  fi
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
  if [[ "$rc" -eq 4 ]]; then
    pass "23. Verrou actif bloque la concurrence (code 4)"
  else
    fail "23. Verrou actif (rc=$rc)"
  fi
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
  if [[ "$rc" -eq 5 ]]; then
    pass "26. Annulation par l'utilisateur (code 5)"
  else
    fail "26. Annulation par l'utilisateur (rc=$rc)"
  fi
}

# ==============================================================================
# 27. Fin d'entrée standard (EOF) sans boucle infinie
# ==============================================================================
t27_eof_safe() {
  nouvel_env "t27"
  local rc=0
  run_in_env bash "$PROJECT_DIR/mac-setup.sh" </dev/null >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -eq 2 ]]; then
    pass "27. Fin d'entrée / non-TTY géré sans boucle infinie"
  else
    fail "27. EOF (rc=$rc)"
  fi
}

# ==============================================================================
# 28. Vérification des codes de sortie (options incompatibles)
# ==============================================================================
t28_exit_codes() {
  nouvel_env "t28"
  local rc=0
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --dry-run --apply >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -eq 2 ]]; then
    pass "28. Code de sortie usage (code 2)"
  else
    fail "28. Code de sortie (rc=$rc)"
  fi
}

# ==============================================================================
# 29. Vérification des rapports
# ==============================================================================
t29_reports() {
  nouvel_env "t29"
  local out
  out="$(run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --profile minimal)"
  if grep -q "RAPPORT FINAL" <<< "$out" && grep -q "SIMULATION" <<< "$out"; then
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
  # shellcheck disable=SC2016
  echo 'export NVM_DIR="$HOME/.nvm"' > "$FAKE_HOME/.zshrc"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy conserver >/dev/null
  if [[ "$(cat "$FAKE_HOME/.zshrc.local")" == 'export MY_LOCAL="ok"' ]] && grep -q 'NVM_DIR' "$FAKE_HOME/.zshrc"; then
    pass "30. Conservation de ~/.zshrc.local et ~/.zshrc personnalisé"
  else
    fail "30. Conservation des fichiers personnels"
  fi
}

# ==============================================================================
# 31. Verrou en initialisation et reprise concurrente d'un verrou abandonné
# ==============================================================================
t31_lock_init_and_recovery_race() {
  nouvel_env "t31"
  local lock_dir="$FAKE_HOME/.mac-setup-backups/.mac-setup.lock"

  # A. Verrou créé sans fichier owner (premier processus suspendu)
  mkdir -p "$lock_dir"
  local rc_init=0
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy remplacer >/dev/null 2>&1 || rc_init=$?
  if [[ "$rc_init" -ne 4 || ! -d "$lock_dir" || -e "$FAKE_HOME/.zshrc" ]]; then
    fail "31. Verrou sans owner non conservé (rc=$rc_init)"
    return
  fi

  # B. Deux processus tentent simultanément de reprendre un verrou abandonné
  printf 'pid=999999\noperation=test-mort\n' > "$lock_dir/owner"
  local rc1=0 rc2=0 pid1 pid2
  # shellcheck disable=SC2016
  run_in_env bash -c '
    set -euo pipefail
    BACKUP_ROOT="$HOME/.mac-setup-backups"
    DRY_RUN=0
    source "$1/scripts/lib/commun.inc"
    source "$1/scripts/lib/verrou.inc"
    acquerir_verrou "reprise-1"
    sleep 0.3
  ' _ "$PROJECT_DIR" >/dev/null 2>&1 &
  pid1=$!
  # shellcheck disable=SC2016
  run_in_env bash -c '
    set -euo pipefail
    BACKUP_ROOT="$HOME/.mac-setup-backups"
    DRY_RUN=0
    source "$1/scripts/lib/commun.inc"
    source "$1/scripts/lib/verrou.inc"
    acquerir_verrou "reprise-2"
    sleep 0.3
  ' _ "$PROJECT_DIR" >/dev/null 2>&1 &
  pid2=$!
  wait "$pid1" || rc1=$?
  wait "$pid2" || rc2=$?

  if [[ ( "$rc1" -eq 0 && "$rc2" -eq 4 ) || ( "$rc1" -eq 4 && "$rc2" -eq 0 ) ]]; then
    pass "31. Verrou protégé pendant l'initialisation et la reprise concurrente"
  else
    fail "31. Reprise concurrente verrou abandonné (rc1=$rc1, rc2=$rc2)"
  fi
}

# ==============================================================================
# 32. Décision ~/.zshrc avant les installations et détection de changement
# ==============================================================================
t32_zshrc_cancel_before_install() {
  nouvel_env "t32a"
  # shellcheck disable=SC2016
  echo 'export NVM_DIR="$HOME/.nvm"' > "$FAKE_HOME/.zshrc"
  local rc=0
  run_in_env_pty "4" bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile terminal >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -ne 5 || -s "$FAKE_STATE/formulas" || -e "$FAKE_HOME/.oh-my-zsh" || -e "$FAKE_HOME/.config/starship.toml" ]] || ! grep -q 'NVM_DIR' "$FAKE_HOME/.zshrc"; then
    fail "32. Annulation ~/.zshrc avant installation (rc=$rc)"
    return
  fi

  # Sous-test B : ~/.zshrc modifié entre la décision et le déploiement
  nouvel_env "t32b"
  echo '# version avant decision' > "$FAKE_HOME/.zshrc"
  cat > "$FAKE_BIN/brew" <<'BREWMODEOF'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  --prefix) echo "/opt/homebrew" ;;
  list) exit 0 ;;
  install)
    echo '# modifie pendant installation' > "$HOME/.zshrc"
    exit 0
    ;;
  *) exit 0 ;;
esac
BREWMODEOF
  chmod +x "$FAKE_BIN/brew"
  local rc_mod=0
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile terminal --zshrc-policy remplacer >/dev/null 2>&1 || rc_mod=$?
  if [[ "$rc_mod" -ne 0 ]] && grep -q 'modifie pendant installation' "$FAKE_HOME/.zshrc"; then
    pass "32. Décision ~/.zshrc avant installations et garde-fou d'empreinte"
  else
    fail "32. Modification concurrente ~/.zshrc non bloquée (rc=$rc_mod)"
  fi
}

# ==============================================================================
# 33. Distinction des sessions sans config et des sauvegardes restaurables
# ==============================================================================
t33_sessions_vs_backups() {
  nouvel_env "t33"
  echo '# initial' > "$FAKE_HOME/.zshrc"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile terminal --zshrc-policy remplacer >/dev/null
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile terminal --zshrc-policy remplacer >/dev/null
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile ia >/dev/null

  local list_out verify_out
  list_out="$(run_in_env bash "$PROJECT_DIR/rollback/rollback-shell.sh" --list)"
  verify_out="$(run_in_env bash "$PROJECT_DIR/rollback/rollback-shell.sh" --verify)"

  if ! grep -q "format: v2" <<< "$list_out" \
     || ! grep -q "profil: terminal" <<< "$list_out" \
     || ! grep -q "profil: ia" <<< "$list_out" \
     || ! grep -q "Sauvegarde intègre" <<< "$verify_out"; then
    fail "33. Distinction sessions vs sauvegardes restaurables"
    return
  fi

  # Une sauvegarde plus récente incomplète doit provoquer une erreur sans repli silencieux
  mkdir -p "$FAKE_HOME/.mac-setup-backups/shell-99999999_999999"
  printf 'version\tetat\trelatif\tdestination\tpermissions\tavant\tdeploie\n' > "$FAKE_HOME/.mac-setup-backups/shell-99999999_999999/manifest.tsv"
  local rc_corrupt=0
  run_in_env bash "$PROJECT_DIR/rollback/rollback-shell.sh" --verify >/dev/null 2>&1 || rc_corrupt=$?
  if [[ "$rc_corrupt" -ne 0 ]]; then
    pass "33. Sessions sans config distinguées et sauvegarde corrompue signalée"
  else
    fail "33. Sauvegarde corrompue silencieusement ignorée"
  fi
}

# ==============================================================================
# 34. Sélection des casks Homebrew sans les formules CLI
# ==============================================================================
t34_brew_casks_only_selection() {
  nouvel_env "t34"
  local out_casks_only out_cli_only out_both out_none

  # Combinaison casks seuls via le profil personnalisé interactif :
  # CLI=n, Casks=o, IA=n, Apps=n, Git=n, Yazi=n, Configs=n
  out_casks_only="$(run_in_env_pty "n|o|n|n|n|n|n" bash "$PROJECT_DIR/scripts/setup-shell.sh" --profile personnalise)"
  if ! grep -q "brew install --cask ghostty" <<< "$out_casks_only" \
     || ! grep -q "brew install --cask font-jetbrains-mono-nerd-font" <<< "$out_casks_only" \
     || grep -q "brew install starship" <<< "$out_casks_only"; then
    fail "34. Profil personnalisé casks seuls inclut des formules CLI ou manque un cask"
    return
  fi

  # Combinaisons CLI seuls, les deux, et aucun via traiter_brewfile
  # shellcheck disable=SC2016
  out_cli_only="$(run_in_env bash -c '
    set -euo pipefail
    DRY_RUN=1
    source "$1/scripts/lib/commun.inc"
    source "$1/scripts/lib/inventaire.inc"
    source "$1/scripts/lib/homebrew.inc"
    traiter_brewfile "$1/config/Brewfile" "manquants" 1 0
  ' _ "$PROJECT_DIR")"
  # shellcheck disable=SC2016
  out_both="$(run_in_env bash -c '
    set -euo pipefail
    DRY_RUN=1
    source "$1/scripts/lib/commun.inc"
    source "$1/scripts/lib/inventaire.inc"
    source "$1/scripts/lib/homebrew.inc"
    traiter_brewfile "$1/config/Brewfile" "manquants" 1 1
  ' _ "$PROJECT_DIR")"
  # shellcheck disable=SC2016
  out_none="$(run_in_env bash -c '
    set -euo pipefail
    DRY_RUN=1
    source "$1/scripts/lib/commun.inc"
    source "$1/scripts/lib/inventaire.inc"
    source "$1/scripts/lib/homebrew.inc"
    traiter_brewfile "$1/config/Brewfile" "manquants" 0 0
  ' _ "$PROJECT_DIR")"

  if grep -q "brew install starship" <<< "$out_cli_only" \
     && ! grep -q "brew install --cask ghostty" <<< "$out_cli_only" \
     && grep -q "brew install starship" <<< "$out_both" \
     && grep -q "brew install --cask ghostty" <<< "$out_both" \
     && [[ -z "$out_none" ]]; then
    pass "34. Séparation formules CLI / casks vérifiée sur les 4 combinaisons"
  else
    fail "34. Séparation formules CLI / casks"
  fi
}

# ==============================================================================
# 35. Vérification et restauration des permissions lors du rollback
# ==============================================================================
t35_rollback_permissions() {
  nouvel_env "t35"
  printf '# secret perso\n' > "$FAKE_HOME/.zshrc"
  chmod 600 "$FAKE_HOME/.zshrc"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --backup-only --apply >/dev/null

  # Modifier uniquement les permissions sans changer le contenu
  local inode_avant
  inode_avant="$(stat -f '%i' "$FAKE_HOME/.zshrc")"
  chmod 644 "$FAKE_HOME/.zshrc"

  local sim_out
  sim_out="$(run_in_env bash "$PROJECT_DIR/rollback/rollback-shell.sh" --dry-run)"
  if ! grep -q "Écart de permissions" <<< "$sim_out" \
     || [[ "$(stat -f '%Lp' "$FAKE_HOME/.zshrc")" != "644" ]]; then
    fail "35. Simulation ne signale pas l'écart de permissions ou modifie le fichier"
    return
  fi

  # Restaurer avec confirmation RESTAURER
  run_in_env_pty "RESTAURER" bash "$PROJECT_DIR/rollback/rollback-shell.sh" --apply >/dev/null
  local mode_apres inode_apres
  mode_apres="$(stat -f '%Lp' "$FAKE_HOME/.zshrc")"
  inode_apres="$(stat -f '%i' "$FAKE_HOME/.zshrc")"
  if [[ "$mode_apres" != "600" || "$inode_apres" != "$inode_avant" || "$(cat "$FAKE_HOME/.zshrc")" != "# secret perso" ]]; then
    fail "35. Permissions ou contenu non restaurés correctement (mode=$mode_apres)"
    return
  fi

  # Vérifier qu'un échec de chmod est signalé (non ignoré)
  chmod 644 "$FAKE_HOME/.zshrc"
  cat > "$FAKE_BIN/chmod" <<'CHMODEOF'
#!/usr/bin/env bash
exit 1
CHMODEOF
  chmod +x "$FAKE_BIN/chmod"
  local rc_chmod=0
  run_in_env_pty "RESTAURER" bash "$PROJECT_DIR/rollback/rollback-shell.sh" --apply >/dev/null 2>&1 || rc_chmod=$?
  rm -f "$FAKE_BIN/chmod"
  if [[ "$rc_chmod" -ne 0 ]]; then
    pass "35. Écart de permissions détecté, corrigé sans réécriture et échec chmod signalé"
  else
    fail "35. Échec de chmod ignoré"
  fi
}

# ==============================================================================
# 36. Configuration CI ShellCheck bloquante et incluant les .inc
# ==============================================================================
t36_ci_shellcheck_strict() {
  local ci_file="$PROJECT_DIR/.github/workflows/ci-macos.yml"
  if [[ -f "$ci_file" ]] \
     && ! grep -E 'shellcheck.*\|\|[[:space:]]*true' "$ci_file" >/dev/null \
     && grep -q '^  push:' "$ci_file" \
     && grep -Fq 'actions/setup-python@' "$ci_file" \
     && grep -Fq 'scripts/lib/*.inc' "$ci_file"; then
    pass "36. Workflow CI ShellCheck strict incluant les bibliothèques .inc"
  else
    fail "36. Workflow CI ShellCheck"
  fi
}

# ==============================================================================
# 37. Contrôle ciblé de la clé racine "$schema" dans les TOML Yazi
# ==============================================================================
t37_yazi_schema_check() {
  nouvel_env "t37"

  # A. Les 3 sources du projet utilisent #:schema et ne contiennent pas "$schema"
  local f schema_url
  for f in yazi keymap theme; do
    schema_url="https://yazi-rs.github.io/schemas/${f}.json"
    # SC2016 intentionnel : \$schema et les classes de caractères restent littéraux.
    # shellcheck disable=SC2016
    if ! grep -Fxq "#:schema ${schema_url}" "$PROJECT_DIR/config/yazi/${f}.toml" \
       || grep -Eq '^[[:space:]]*["'\'']?\$schema["'\'']?[[:space:]]*=' "$PROJECT_DIR/config/yazi/${f}.toml"; then
      fail "37. Source Yazi invalide : config/yazi/${f}.toml"
      return
    fi
  done

  # B. Une source fautive dans chacun des 3 fichiers bloque le diagnostic quand
  #    besoin_configs=1, et n'empêche pas un profil sans configs (besoin_configs=0)
  local fake_cfg="$TEST_ROOT/t37/fake-config"
  cp -R "$PROJECT_DIR/config" "$fake_cfg"
  local rc_src out_src rc_nocfg
  for f in yazi keymap theme; do
    cp "$PROJECT_DIR/config/yazi/${f}.toml" "$fake_cfg/yazi/${f}.toml"
    # shellcheck disable=SC2016
    printf '"$schema" = "https://yazi-rs.github.io/schemas/%s.json"\n[mgr]\n' "$f" > "$fake_cfg/yazi/${f}.toml"

    rc_src=0
    # shellcheck disable=SC2016
    out_src="$(run_in_env bash -c '
      set -euo pipefail
      CONFIG_DIR="$2"
      OH_MY_ZSH_DIR="$HOME/.oh-my-zsh"
      ZSH_CUSTOM_DIR="$OH_MY_ZSH_DIR/custom"
      BACKUP_ROOT="$HOME/.mac-setup-backups"
      YAZI_FLAVORS_DIR="$HOME/.config/yazi/flavors"
      source "$1/scripts/lib/commun.inc"
      source "$1/scripts/lib/inventaire.inc"
      source "$1/scripts/lib/diagnostic.inc"
      executer_diagnostic_complet 0 0 1 strict
    ' _ "$PROJECT_DIR" "$fake_cfg" 2>&1)" || rc_src=$?

    rc_nocfg=0
    # shellcheck disable=SC2016
    run_in_env bash -c '
      set -euo pipefail
      CONFIG_DIR="$2"
      OH_MY_ZSH_DIR="$HOME/.oh-my-zsh"
      ZSH_CUSTOM_DIR="$OH_MY_ZSH_DIR/custom"
      BACKUP_ROOT="$HOME/.mac-setup-backups"
      YAZI_FLAVORS_DIR="$HOME/.config/yazi/flavors"
      source "$1/scripts/lib/commun.inc"
      source "$1/scripts/lib/inventaire.inc"
      source "$1/scripts/lib/diagnostic.inc"
      executer_diagnostic_complet 0 0 0 strict
    ' _ "$PROJECT_DIR" "$fake_cfg" >/dev/null 2>&1 || rc_nocfg=$?

    cp "$PROJECT_DIR/config/yazi/${f}.toml" "$fake_cfg/yazi/${f}.toml"

    if [[ "$rc_src" -eq 0 || "$rc_nocfg" -ne 0 ]] \
       || ! grep -Fq "yazi/${f}.toml (ligne 1)" <<< "$out_src"; then
      fail "37. Détection source fautive Yazi (${f}.toml : rc_src=$rc_src, rc_nocfg=$rc_nocfg)"
      return
    fi
  done

  # C. Des copies installées fautives sont signalées en avertissement sans bloquer
  #    et sont remplacées par les sources corrigées lors de --apply
  mkdir -p "$FAKE_HOME/.config/yazi"
  for f in yazi keymap theme; do
    # shellcheck disable=SC2016
    printf '# ancienne copie\n"$schema" = "https://yazi-rs.github.io/schemas/%s.json"\n[mgr]\n' "$f" > "$FAKE_HOME/.config/yazi/${f}.toml"
  done

  local status_rc=0 status_out
  status_out="$(run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --status --profile minimal 2>&1)" || status_rc=$?
  if [[ "$status_rc" -ne 0 ]] \
     || ! grep -Fq "copie installée $FAKE_HOME/.config/yazi/yazi.toml (ligne 2)" <<< "$status_out" \
     || ! grep -Fq "copie installée $FAKE_HOME/.config/yazi/keymap.toml (ligne 2)" <<< "$status_out" \
     || ! grep -Fq "copie installée $FAKE_HOME/.config/yazi/theme.toml (ligne 2)" <<< "$status_out"; then
    fail "37. Copies installées fautives non signalées sans blocage (rc=$status_rc)"
    return
  fi

  local apply_rc=0
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy remplacer >/dev/null 2>&1 || apply_rc=$?
  if [[ "$apply_rc" -ne 0 ]] \
     || ! cmp -s "$PROJECT_DIR/config/yazi/yazi.toml" "$FAKE_HOME/.config/yazi/yazi.toml" \
     || ! cmp -s "$PROJECT_DIR/config/yazi/keymap.toml" "$FAKE_HOME/.config/yazi/keymap.toml" \
     || ! cmp -s "$PROJECT_DIR/config/yazi/theme.toml" "$FAKE_HOME/.config/yazi/theme.toml"; then
    fail "37. Remplacement des copies Yazi fautives échoué (rc=$apply_rc)"
    return
  fi

  pass "37. Contrôle ciblé Yazi (#:schema, blocage sources fautives, avertissement copies installées)"
}

t38_interruption_avant_config() {
  nouvel_env "t38"
  local rc=0
  echo '# état initial' > "$FAKE_HOME/.zshrc"
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy remplacer >/dev/null
  # shellcheck disable=SC2016
  run_in_env bash -c 'export TEST_SETUP_PID=$$; exec bash "$1" --apply --profile terminal' \
    _ "$PROJECT_DIR/scripts/setup-shell.sh" >/dev/null 2>&1 || rc=$?
  local liste
  liste="$(run_in_env bash "$PROJECT_DIR/rollback/rollback-shell.sh" --list)"
  if [[ "$rc" -ne 130 || "$liste" != *"interrompue avant config"* ]] || ! run_in_env bash "$PROJECT_DIR/rollback/rollback-shell.sh" --verify >/dev/null; then
    fail "38. Interruption avant configuration ou sélection automatique (rc=$rc)"
    return
  fi
  run_in_env_pty "RESTAURER" bash "$PROJECT_DIR/rollback/rollback-shell.sh" --apply >/dev/null
  if [[ "$(cat "$FAKE_HOME/.zshrc")" == "# état initial" ]]; then
    pass "38. Retour arrière après interruption Homebrew"
  else
    fail "38. Restauration après interruption Homebrew"
  fi
}

t39_permissions_deploiement() {
  local mode
  for mode in 600 644; do
    nouvel_env "t39-$mode"
    echo '# original' > "$FAKE_HOME/.zshrc"
    chmod "$mode" "$FAKE_HOME/.zshrc"
    run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile minimal --zshrc-policy remplacer >/dev/null
    if [[ "$(stat -f '%Lp' "$FAKE_HOME/.zshrc")" != 600 ]]; then
      fail "39. Permissions après déploiement depuis $mode"
      return
    fi
    run_in_env_pty "RESTAURER" bash "$PROJECT_DIR/rollback/rollback-shell.sh" --apply >/dev/null
    if [[ "$(stat -f '%Lp' "$FAKE_HOME/.zshrc")" != "$mode" ]]; then
      fail "39. Permissions après restauration depuis $mode"
      return
    fi
  done
  pass "39. Permissions privées au déploiement et restauration du mode initial"
}

t40_casks_maintenance() {
  nouvel_env "t40"
  local avec sans
  echo ghostty > "$FAKE_STATE/casks"
  echo ghostty > "$FAKE_STATE/outdated_casks"
  sans="$(run_in_env bash "$PROJECT_DIR/scripts/update-shell.sh" --check)"
  avec="$(run_in_env bash "$PROJECT_DIR/scripts/update-shell.sh" --check --include-core-casks)"
  if [[ "$sans" != *"brew upgrade --cask ghostty"* && "$avec" == *"brew upgrade --cask ghostty"* && "$avec" != *"brew install --cask"* ]]; then
    pass "40. Maintenance facultative des casks installés"
  else
    fail "40. Plan de mise à jour des casks"
  fi
}

t41_parents_intermediaires() {
  local parent rc
  for parent in .config/ghostty .oh-my-zsh/custom/plugins; do
    nouvel_env "t41-${parent##*/}"
    mkdir -p "$FAKE_HOME/${parent%/*}" "$FAKE_HOME/cible"
    ln -s "$FAKE_HOME/cible" "$FAKE_HOME/$parent"
    rc=0
    run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile dev --zshrc-policy remplacer >/dev/null 2>&1 || rc=$?
    if [[ "$rc" != 3 || -e "$FAKE_STATE/formulas" || -e "$FAKE_STATE/casks" ]]; then
      fail "41. Parent intermédiaire accepté ou détection tardive ($parent, rc=$rc)"
      return
    fi
  done
  pass "41. Parents intermédiaires refusés avant Homebrew"
}

t42_apps_hors_brew() {
  nouvel_env "t42"
  local diagnostic plan
  mkdir -p "$FAKE_STATE/Applications/Ghostty.app" "$FAKE_HOME/Applications/Droppy.app"
  diagnostic="$(run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --status --profile complet 2>&1)"
  plan="$(run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --profile complet 2>&1)"
  if [[ "$diagnostic" != *"$FAKE_STATE/Applications/Ghostty.app"* || "$diagnostic" != *"$FAKE_HOME/Applications/Droppy.app"* \
     || "$plan" == *"brew install --cask ghostty"* || "$plan" == *"brew install --cask droppy"* ]]; then
    fail "42. Diagnostic ou simulation des applications hors Homebrew"
    return
  fi
  run_in_env bash "$PROJECT_DIR/scripts/setup-shell.sh" --apply --profile complet --zshrc-policy remplacer </dev/null >/dev/null
  if grep -Eq '^(ghostty|droppy)$' "$FAKE_STATE/casks" || ! grep -qx 'font-jetbrains-mono-nerd-font' "$FAKE_STATE/casks"; then
    fail "42. Conservation des applications hors Homebrew"
  else
    pass "42. Applications système et utilisateur conservées"
  fi
}

t43_zsh_bat_fzf() {
  nouvel_env "t43"
  local sortie
  # Les deux versions simulées produisent du code, seule la seconde réussit.
  # shellcheck disable=SC2016
  if sortie="$(run_in_env /bin/zsh -f -c '
    function bat { print -r -- "$*" }
    function defaults { return 1 }
    function fzf { print "FZF_CHARGE=oui"; print -u2 "option inconnue"; return 1 }
    source "$1"
    [[ -z "$FZF_CHARGE" && "$aliases[cat]" == "bat --paging=never" ]] || exit 1
    function fzf { print "FZF_CHARGE=oui" }
    source "$1"
    [[ "$FZF_CHARGE" == oui ]]
  ' _ "$PROJECT_DIR/config/zshrc" 2>&1)" && [[ -z "$sortie" ]]; then
    pass "43. Alias bat et intégration conditionnelle de fzf"
  else
    fail "43. Initialisation Zsh ($sortie)"
  fi
}

t44_revision_verrouillee() {
  nouvel_env "t44"
  local projet="$TEST_ROOT/t44/projet" revision sortie
  mkdir -p "$projet/config"
  cp -R "$PROJECT_DIR/scripts" "$projet/"
  # Valeur synthétique réservée au faux Git de ce test.
  revision="$(printf '%040d' 42)"
  printf 'oh-my-zsh\t%s\n' "$revision" > "$projet/config/plugins-lock.tsv"
  run_in_env "$FAKE_BIN/git" clone https://github.com/ohmyzsh/ohmyzsh.git "$FAKE_HOME/.oh-my-zsh"
  run_in_env bash "$projet/scripts/update-shell.sh" --brew-mode ignorer --apply >/dev/null
  sortie="$(run_in_env bash "$projet/scripts/update-shell.sh" --brew-mode ignorer --check)"
  if [[ "$(cat "$FAKE_HOME/.oh-my-zsh/.git/fake_head")" == "$revision" && "$sortie" == *"déjà sur la révision verrouillée"* ]]; then
    pass "44. Alignement du dépôt simulé sur le verrou et second passage stable"
  else
    fail "44. Révision Git verrouillée"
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
  t31_lock_init_and_recovery_race
  t32_zshrc_cancel_before_install
  t33_sessions_vs_backups
  t34_brew_casks_only_selection
  t35_rollback_permissions
  t36_ci_shellcheck_strict
  t37_yazi_schema_check
  t38_interruption_avant_config
  t39_permissions_deploiement
  t40_casks_maintenance
  t41_parents_intermediaires
  t42_apps_hors_brew
  t43_zsh_bat_fzf
  t44_revision_verrouillee

  echo ""
  echo "=== Bilan : $PASS_COUNT réussis, $FAIL_COUNT échoués ==="
  [[ "$FAIL_COUNT" -eq 0 ]]
}

main "$@"
