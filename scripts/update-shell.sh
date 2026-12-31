#!/usr/bin/env bash
# ==============================================================================
# Script      : update-shell.sh
# Objectif    : Mettre à jour de manière contrôlée et sécurisée les outils CLI
#               Homebrew du projet, Oh My Zsh, les plugins Zsh externes et les
#               flavors Yazi.
#
# Cible       : macOS (Apple Silicon et Intel), compatible Bash 3.2+.
# Prérequis   : Homebrew et Git déjà installés.
#
# Options     :
#   --dry-run             Mode simulation par défaut (aucune modification)
#   --apply               Applique réellement les mises à jour
#   --check, --status     Vérifie les mises à jour disponibles (lecture seule)
#   --brew-mode <mode>    maj (défaut) | ignorer
#   --include-core-casks  Inclut Ghostty et la police JetBrains Mono Nerd Font
#   --include-ia          Inclut les casks de config/Brewfile.ia
#   --include-apps        Inclut les casks de config/Brewfile.apps
#   --log                 Active un journal persistant (uniquement avec --apply)
#   -h, --help            Affiche cette aide
#
# Effets sur le système (uniquement avec --apply) :
#   - Verrouille l'opération contre les exécutions simultanées
#   - Actualise l'index Homebrew ('brew update') puis met à jour uniquement les
#     outils du projet sélectionnés et déjà installés (jamais tout le Mac)
#   - Vérifie provenance, branche, upstream et propreté de chaque dépôt Git
#     avant d'appliquer 'git pull --ff-only'
#   - Met à jour les packages/flavors Yazi via 'ya pkg upgrade' (si présents)
#
# Retour arrière :
#   Les révisions Git avant/après sont affichées. Les fichiers de configuration
#   (~/.zshrc, etc.) ne sont pas modifiés par ce script.
# ==============================================================================

set -euo pipefail

# --- Constantes et chemins ---
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CONFIG_DIR="$PROJECT_DIR/config"

OH_MY_ZSH_DIR="$HOME/.oh-my-zsh"
ZSH_CUSTOM_DIR="${ZSH_CUSTOM:-$OH_MY_ZSH_DIR/custom}"
BACKUP_ROOT="$HOME/.mac-setup-backups"
YAZI_PACKAGE_FILE="$HOME/.config/yazi/package.toml"

# --- Chargement des bibliothèques ---
# shellcheck source=scripts/lib/commun.inc
source "$SCRIPT_DIR/lib/commun.inc"
# shellcheck source=scripts/lib/verrou.inc
source "$SCRIPT_DIR/lib/verrou.inc"
# shellcheck source=scripts/lib/inventaire.inc
source "$SCRIPT_DIR/lib/inventaire.inc"
# shellcheck source=scripts/lib/homebrew.inc
source "$SCRIPT_DIR/lib/homebrew.inc"
# shellcheck source=scripts/lib/git-plugins.inc
source "$SCRIPT_DIR/lib/git-plugins.inc"
# shellcheck source=scripts/lib/diagnostic.inc
source "$SCRIPT_DIR/lib/diagnostic.inc"

# --- Modes et options ---
DRY_RUN=1
SEEN_DRY_RUN=0
SEEN_APPLY=0
BREW_MODE="maj"
INCLUDE_CORE_CASKS=0
INCLUDE_IA=0
INCLUDE_APPS=0

# --- Aide ---
usage() {
  cat <<'EOF'
Usage : bash scripts/update-shell.sh [OPTIONS]

Met à jour uniquement les outils Homebrew du projet (jamais tout le Mac),
Oh My Zsh, les plugins Zsh vérifiés et les flavors Yazi.
Par défaut, s'exécute en mode simulation (--dry-run).

Options :
  --dry-run             Affiche les actions prévues sans rien modifier (défaut)
  --apply               Applique réellement les mises à jour
  --check, --status     Alias de --dry-run (consultation seule)
  --brew-mode <mode>    maj (défaut) | ignorer
  --include-core-casks  Inclut Ghostty et la police JetBrains Mono Nerd Font
  --include-ia          Inclut config/Brewfile.ia
  --include-apps        Inclut config/Brewfile.apps
  --log                 Active un journal persistant (uniquement avec --apply)
  -h, --help            Affiche cette aide

Exemples :
  bash scripts/update-shell.sh
  bash scripts/update-shell.sh --apply
  bash scripts/update-shell.sh --brew-mode ignorer --apply
EOF
}

# --- Analyse des arguments ---
parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dry-run|--check|--status)
        SEEN_DRY_RUN=1
        DRY_RUN=1
        ;;
      --apply)
        SEEN_APPLY=1
        DRY_RUN=0
        ;;
      --brew-mode)
        if [[ $# -lt 2 || -z "${2:-}" ]]; then
          log_error "L'option --brew-mode attend 'maj' ou 'ignorer'."
          exit "$EXIT_USAGE"
        fi
        BREW_MODE="$2"
        shift
        ;;
      --include-core-casks)
        INCLUDE_CORE_CASKS=1
        ;;
      --include-ia)
        INCLUDE_IA=1
        ;;
      --include-apps)
        INCLUDE_APPS=1
        ;;
      --log)
        ENABLE_LOG=1
        ;;
      -h|--help)
        usage
        exit "$EXIT_OK"
        ;;
      *)
        log_error "Option inconnue : $1"
        usage >&2
        exit "$EXIT_USAGE"
        ;;
    esac
    shift
  done

  if [[ "$SEEN_DRY_RUN" -eq 1 && "$SEEN_APPLY" -eq 1 ]]; then
    log_error "Les options --dry-run/--check et --apply sont incompatibles."
    exit "$EXIT_USAGE"
  fi

  case "$BREW_MODE" in
    maj|ignorer) ;;
    *)
      log_error "Mode Homebrew inconnu : $BREW_MODE (attendu : maj ou ignorer)."
      exit "$EXIT_USAGE"
      ;;
  esac
}

# --- Prérequis ---
check_prerequisites() {
  local besoin_brew=1
  if [[ -z "${HOME:-}" || ! -d "$HOME" ]]; then
    log_error "Variable HOME invalide ou dossier utilisateur introuvable."
    exit "$EXIT_PREREQ"
  fi
  if [[ "$BREW_MODE" == ignorer ]]; then
    besoin_brew=0
  fi
  # Refuser les redirections par lien avant même la mise à jour Homebrew.
  local entree nom type_dest dest
  verifier_chaine_parents "$BACKUP_ROOT" "Sauvegardes" || exit "$EXIT_PREREQ"
  for entree in "${GIT_REPOS_INVENTAIRE[@]}"; do
    IFS='|' read -r nom _ type_dest _ <<< "$entree"
    dest="$(resoudre_chemin_repo "$nom" "$type_dest")"
    verifier_chaine_parents "$dest" "Dépôt Git $nom" || exit "$EXIT_PREREQ"
  done
  if [[ -f "$YAZI_PACKAGE_FILE" ]]; then
    verifier_chaine_parents "$HOME/.config/yazi/flavors" "Thèmes Yazi" || exit "$EXIT_PREREQ"
    local flavor
    for flavor in "${YAZI_FLAVORS_INVENTAIRE[@]}"; do
      verifier_chaine_parents "$HOME/.config/yazi/flavors/$flavor.yazi" "Thème $flavor" || exit "$EXIT_PREREQ"
    done
  fi
  verifier_prerequis_logiciels "$besoin_brew" 1
  afficher_bilan_prerequis "$besoin_brew" 1
  if [[ "$PREREQUIS_MANQUANTS" -gt 0 ]]; then
    exit "$EXIT_PREREQ"
  fi
}

# --- Étape 1 : Mises à jour Homebrew ciblées ---
update_brew_section() {
  if [[ "$BREW_MODE" == "ignorer" ]]; then
    log_info "=== 1. Homebrew (ignoré à la demande) ==="
    return 0
  fi

  log_info "=== 1. Mise à jour ciblée des outils Homebrew du projet ==="
  afficher_note_effets_homebrew

  # En mode réel uniquement, rafraîchir l'index Homebrew avant de vérifier outdated.
  if [[ "$DRY_RUN" -eq 0 ]]; then
    if ! brew update; then
      log_error "Échec de 'brew update'. Vérification des mises à jour interrompue."
      return 1
    fi
  else
    log_info "[SIMULATION] brew update (en simulation, la liste reflète l'index local actuel)"
  fi

  local erreurs=0
  traiter_brewfile "$CONFIG_DIR/Brewfile" "maj" 1 "$INCLUDE_CORE_CASKS" || erreurs=$((erreurs + 1))

  if [[ "$INCLUDE_IA" -eq 1 && -f "$CONFIG_DIR/Brewfile.ia" ]]; then
    log_info "--- Groupe facultatif : Outils IA (config/Brewfile.ia) ---"
    traiter_brewfile "$CONFIG_DIR/Brewfile.ia" "maj" 1 1 || erreurs=$((erreurs + 1))
  fi

  if [[ "$INCLUDE_APPS" -eq 1 && -f "$CONFIG_DIR/Brewfile.apps" ]]; then
    log_info "--- Groupe facultatif : Applications macOS (config/Brewfile.apps) ---"
    traiter_brewfile "$CONFIG_DIR/Brewfile.apps" "maj" 1 1 || erreurs=$((erreurs + 1))
  fi

  return "$erreurs"
}

# --- Étape 2 : Mises à jour Git sécurisées (Oh My Zsh + plugins) ---
update_git_section() {
  log_info "=== 2. Mise à jour sécurisée d'Oh My Zsh et des plugins Zsh ==="
  local erreurs=0
  local entree nom url type_dest branche sentinelle dest
  for entree in "${GIT_REPOS_INVENTAIRE[@]}"; do
    IFS='|' read -r nom url type_dest branche sentinelle <<< "$entree"
    dest="$(resoudre_chemin_repo "$nom" "$type_dest")"
    mettre_a_jour_repo_git_securise "$nom" "$url" "$dest" "$branche" "$sentinelle" || erreurs=$((erreurs + 1))
  done
  return "$erreurs"
}

# --- Étape 3 : Flavors Yazi ---
update_yazi_section() {
  log_info "=== 3. Mise à jour des thèmes (flavors) Yazi ==="
  if ! command -v ya >/dev/null 2>&1; then
    log_warn "Commande 'ya' absente (Yazi non installé, étape ignorée)."
    RPT_IGNORED=$((RPT_IGNORED + 1))
    return 0
  fi

  if [[ ! -f "$YAZI_PACKAGE_FILE" ]]; then
    log_warn "Aucun package Yazi installé ($YAZI_PACKAGE_FILE absent, étape ignorée)."
    RPT_IGNORED=$((RPT_IGNORED + 1))
    return 0
  fi

  log_info "Mise à jour des packages/flavors Yazi"
  if ! run ya pkg upgrade; then
    log_error "Échec de la mise à jour des packages Yazi."
    return 1
  fi
  return 0
}

# --- Point d'entrée ---
main() {
  parse_args "$@"
  check_prerequisites

  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_info "Mode SIMULATION actif (--dry-run par défaut). Aucune modification ne sera effectuée."
  else
    log_info "Mode APPLICATION actif (--apply)."
    acquerir_verrou "update-shell"
    init_log_file "update-shell"
  fi

  local err_etapes=0
  update_brew_section || err_etapes=$((err_etapes + 1))
  update_git_section || err_etapes=$((err_etapes + 1))
  update_yazi_section || err_etapes=$((err_etapes + 1))

  if [[ "$DRY_RUN" -eq 1 ]]; then
    if [[ "$err_etapes" -gt 0 || "$RPT_ERRORS" -gt 0 ]]; then
      afficher_rapport_final "Simulation terminée avec erreurs"
      exit "$EXIT_PARTIAL"
    fi
    afficher_rapport_final "Simulation réussie (aucune modification)"
    log_info "Pour appliquer réellement : bash scripts/update-shell.sh --apply"
    exit "$EXIT_OK"
  fi

  if [[ "$err_etapes" -gt 0 || "$RPT_ERRORS" -gt 0 ]]; then
    afficher_rapport_final "Succès partiel (vérifie les erreurs ci-dessus)"
    exit "$EXIT_PARTIAL"
  fi

  log_info "Ouvre une nouvelle fenêtre Ghostty (ou exécute 'exec zsh') si des plugins Zsh ont été mis à jour."
  afficher_rapport_final "Mises à jour terminées avec succès"
  exit "$EXIT_OK"
}

main "$@"
