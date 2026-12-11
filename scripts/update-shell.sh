#!/usr/bin/env bash
# ==============================================================================
# Script      : update-shell.sh
# Objectif    : Mettre à jour les outils CLI Homebrew du setup, Oh My Zsh,
#               les plugins Zsh externes et les flavors Yazi.
#
# Cible       : macOS (Apple Silicon et Intel), compatible Bash 3.2+.
# Prérequis   : Homebrew et Git déjà installés ; environnement déjà déployé
#               avec scripts/setup-shell.sh.
#
# Options     :
#   --dry-run   Mode simulation par défaut (affiche les actions sans rien modifier)
#   --apply     Applique réellement les mises à jour
#   -h, --help  Affiche cette aide
#
# Effets sur le système (uniquement avec --apply) :
#   - Exécute 'brew update' puis 'brew upgrade' uniquement sur les formules du
#     projet déjà installées et obsolètes
#   - Met à jour ~/.oh-my-zsh et les 5 plugins Zsh via 'git pull --ff-only'
#     (uniquement si le dépôt est propre, sans modification locale)
#   - Met à jour les packages/flavors Yazi via 'ya pkg upgrade' (si présent)
#
# Retour arrière :
#   Les mises à jour Git utilisent --ff-only (aucune réécriture d'historique).
#   Les fichiers de configuration (~/.zshrc, etc.) ne sont pas modifiés par ce
#   script ; pour les redéployer, utiliser scripts/setup-shell.sh.
# ==============================================================================

set -euo pipefail

# --- Constantes et chemins ---
OH_MY_ZSH_DIR="$HOME/.oh-my-zsh"
ZSH_CUSTOM_DIR="${ZSH_CUSTOM:-$OH_MY_ZSH_DIR/custom}"
YAZI_PACKAGE_FILE="$HOME/.config/yazi/package.toml"

BREW_FORMULAS=(
  "starship"
  "zoxide"
  "fzf"
  "eza"
  "bat"
  "ripgrep"
  "fd"
  "git-delta"
  "lazygit"
  "tlrc"
  "yazi"
  "jq"
  "poppler"
  "sevenzip"
  "ffmpeg"
  "imagemagick"
)

ZSH_PLUGINS=(
  "fzf-tab"
  "zsh-completions"
  "zsh-autosuggestions"
  "zsh-syntax-highlighting"
  "zsh-history-substring-search"
)

# --- Modes d'exécution ---
DRY_RUN=1
SEEN_DRY_RUN=0
SEEN_APPLY=0

# --- Couleurs (désactivées hors terminal) ---
if [[ -t 1 ]]; then
  C_RESET=$'\033[0m'
  C_BLUE=$'\033[0;34m'
  C_GREEN=$'\033[0;32m'
  C_YELLOW=$'\033[0;33m'
  C_RED=$'\033[0;31m'
else
  C_RESET=""
  C_BLUE=""
  C_GREEN=""
  C_YELLOW=""
  C_RED=""
fi

# --- Journalisation ---
log_info() {
  printf '%s[INFO]%s %s\n' "$C_BLUE" "$C_RESET" "$*"
}

log_ok() {
  printf '%s[OK]%s %s\n' "$C_GREEN" "$C_RESET" "$*"
}

log_warn() {
  printf '%s[WARN]%s %s\n' "$C_YELLOW" "$C_RESET" "$*"
}

log_error() {
  printf '%s[ERREUR]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2
}

# --- Enveloppe d'exécution ---
run() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_info "[SIMULATION] $*"
  else
    "$@"
  fi
}

# --- Aide ---
usage() {
  cat <<'EOF'
Usage : bash scripts/update-shell.sh [OPTIONS]

Met à jour les formules Homebrew du setup, Oh My Zsh, les plugins Zsh externes
et les flavors Yazi. Par défaut, s'exécute en mode simulation (--dry-run).

Options :
  --dry-run    Affiche les actions prévues sans rien modifier (défaut)
  --apply      Applique réellement les mises à jour
  -h, --help   Affiche cette aide

Exemples :
  bash scripts/update-shell.sh
  bash scripts/update-shell.sh --apply
EOF
}

# --- Analyse des arguments ---
parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dry-run)
        SEEN_DRY_RUN=1
        DRY_RUN=1
        ;;
      --apply)
        SEEN_APPLY=1
        DRY_RUN=0
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        log_error "Option inconnue : $1"
        usage >&2
        exit 2
        ;;
    esac
    shift
  done

  if [[ "$SEEN_DRY_RUN" -eq 1 && "$SEEN_APPLY" -eq 1 ]]; then
    log_error "Les options --dry-run et --apply sont incompatibles."
    exit 2
  fi
}

# --- Vérification des prérequis ---
check_prerequisites() {
  local missing=0

  if [[ -z "${HOME:-}" || ! -d "$HOME" ]]; then
    log_error "Variable HOME invalide ou dossier utilisateur introuvable."
    exit 1
  fi

  if ! command -v brew >/dev/null 2>&1; then
    log_error "Homebrew n'est pas détecté dans le PATH."
    missing=1
  else
    log_ok "Homebrew détecté : $(command -v brew)"
  fi

  if ! command -v git >/dev/null 2>&1; then
    log_error "Git n'est pas détecté dans le PATH."
    missing=1
  else
    log_ok "Git détecté : $(command -v git)"
  fi

  if [[ "$missing" -ne 0 ]]; then
    exit 1
  fi
}

# --- Étape 1 : Mise à jour des formules Homebrew du setup ---
update_brew_formulas() {
  log_info "=== 1. Mise à jour des outils CLI Homebrew ==="
  run brew update

  local outdated_list
  outdated_list="$(brew outdated --formula --quiet 2>/dev/null || true)"

  local formula
  local upgraded=0
  for formula in "${BREW_FORMULAS[@]}"; do
    if ! brew list --formula "$formula" >/dev/null 2>&1; then
      log_warn "Formule absente (ignorée) : $formula"
      continue
    fi

    if printf '%s\n' "$outdated_list" | grep -qx "$formula"; then
      log_info "Mise à jour de la formule : $formula"
      run brew upgrade "$formula"
      upgraded=$((upgraded + 1))
    else
      log_ok "Déjà à jour : $formula"
    fi
  done

  if [[ "$upgraded" -eq 0 ]]; then
    log_ok "Toutes les formules installées du setup sont déjà à jour."
  fi
}

# --- Utilitaire de mise à jour Git (--ff-only uniquement si dépôt propre) ---
update_git_repo() {
  local label="$1"
  local repo_dir="$2"

  if [[ ! -d "$repo_dir" ]]; then
    log_warn "$label absent (ignoré) : $repo_dir"
    return 0
  fi

  if [[ ! -d "$repo_dir/.git" ]]; then
    log_warn "$label n'est pas un dépôt Git (ignoré) : $repo_dir"
    return 0
  fi

  if [[ -n "$(git -C "$repo_dir" status --porcelain 2>/dev/null || true)" ]]; then
    log_warn "$label contient des modifications locales (ignoré par sécurité) : $repo_dir"
    return 0
  fi

  log_info "Mise à jour de $label : $repo_dir"
  run git -C "$repo_dir" pull --ff-only
}

# --- Étape 2 : Mise à jour d'Oh My Zsh ---
update_oh_my_zsh() {
  log_info "=== 2. Mise à jour de Oh My Zsh ==="
  update_git_repo "Oh My Zsh" "$OH_MY_ZSH_DIR"
}

# --- Étape 3 : Mise à jour des plugins Zsh ---
update_zsh_plugins() {
  log_info "=== 3. Mise à jour des plugins Zsh ==="
  local plugin
  for plugin in "${ZSH_PLUGINS[@]}"; do
    update_git_repo "Plugin $plugin" "$ZSH_CUSTOM_DIR/plugins/$plugin"
  done
}

# --- Étape 4 : Mise à jour des flavors Yazi ---
update_yazi_flavors() {
  log_info "=== 4. Mise à jour des thèmes (flavors) Yazi ==="
  if ! command -v ya >/dev/null 2>&1; then
    log_warn "Commande 'ya' absente (Yazi non installé, étape ignorée)."
    return 0
  fi

  if [[ ! -f "$YAZI_PACKAGE_FILE" ]]; then
    log_warn "Aucun package Yazi installé ($YAZI_PACKAGE_FILE absent, étape ignorée)."
    return 0
  fi

  log_info "Mise à jour des packages/flavors Yazi"
  run ya pkg upgrade
}

# --- Bilan final ---
print_summary() {
  echo ""
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_info "=== Fin de la simulation (aucune modification effectuée) ==="
    log_info "Pour appliquer réellement : bash scripts/update-shell.sh --apply"
  else
    log_ok "=== Mises à jour terminées ==="
    log_info "Ouvre une nouvelle fenêtre Ghostty (ou exécute 'exec zsh') si des plugins Zsh ont été mis à jour."
  fi
}

# --- Point d'entrée ---
main() {
  parse_args "$@"

  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_info "Mode SIMULATION actif (--dry-run par défaut). Aucune modification ne sera effectuée."
  else
    log_info "Mode APPLICATION actif (--apply)."
  fi

  check_prerequisites
  update_brew_formulas
  update_oh_my_zsh
  update_zsh_plugins
  update_yazi_flavors
  print_summary
}

main "$@"
