#!/usr/bin/env bash
# ==============================================================================
# Script      : setup-shell.sh
# Objectif    : Installer les outils CLI modernes, Oh My Zsh, les plugins Zsh,
#               les flavors Yazi et déployer les configurations Zsh, Starship,
#               Ghostty, Yazi et bat selon le profil choisi.
#
# Cible       : macOS (Apple Silicon et Intel), compatible Bash 3.2+.
# Prérequis   : Homebrew et Git (selon les composants sélectionnés).
#
# Options     :
#   --dry-run                  Mode simulation par défaut (aucune modification)
#   --apply                    Applique réellement les actions
#   --status, --check          Diagnostic complet en lecture seule
#   --profile <nom>            Profil : minimal | terminal (défaut) | dev |
#                              ia | apps | complet | personnalise
#   --brew-mode <mode>         manquants (défaut) | maj | selection | ignorer
#   --zshrc-policy <mode>      demander (défaut) | conserver | remplacer
#   --backup-only              Crée uniquement une sauvegarde de l'état actuel
#   --log                      Active un journal persistant (mode --apply seul)
#   -h, --help                 Affiche cette aide
#
# Effets sur le système (uniquement avec --apply) :
#   - Crée un verrou d'exécution dans ~/.mac-setup-backups/.mac-setup.lock
#   - Installe les paquets Homebrew sélectionnés sans mise à jour globale implicite
#   - Clone Oh My Zsh et les 5 plugins Zsh depuis leurs dépôts officiels
#   - Installe les flavors Yazi Catppuccin Mocha et Latte via 'ya'
#   - Sauvegarde l'état initial et les fichiers existants (manifeste v2 + SHA-256)
#   - Déploie les configurations choisies (avec protection interactive de ~/.zshrc)
#
# Retour arrière :
#   bash rollback/rollback-shell.sh --dry-run
#   bash rollback/rollback-shell.sh --apply
# ==============================================================================

set -euo pipefail

# --- Constantes et chemins ---
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CONFIG_DIR="$PROJECT_DIR/config"

OH_MY_ZSH_DIR="$HOME/.oh-my-zsh"
ZSH_CUSTOM_DIR="${ZSH_CUSTOM:-$OH_MY_ZSH_DIR/custom}"
BACKUP_ROOT="$HOME/.mac-setup-backups"
TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
BACKUP_DIR="$BACKUP_ROOT/shell-$TIMESTAMP"
SESSION_DIR="$BACKUP_ROOT/session-$TIMESTAMP"
BACKUP_CREATED=0
SESSION_CREATED=0
NB_COPIES=0

GHOSTTY_MACOS_ALT_DIR="$HOME/Library/Application Support/com.mitchellh.ghostty"
YAZI_FLAVORS_DIR="$HOME/.config/yazi/flavors"

# --- Chargement des bibliothèques communes ---
# shellcheck source=scripts/lib/commun.inc
source "$SCRIPT_DIR/lib/commun.inc"
# shellcheck source=scripts/lib/verrou.inc
source "$SCRIPT_DIR/lib/verrou.inc"
# shellcheck source=scripts/lib/inventaire.inc
source "$SCRIPT_DIR/lib/inventaire.inc"
# shellcheck source=scripts/lib/sauvegarde.inc
source "$SCRIPT_DIR/lib/sauvegarde.inc"
# shellcheck source=scripts/lib/zsh-protection.inc
source "$SCRIPT_DIR/lib/zsh-protection.inc"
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
MODE_STATUS=0
MODE_BACKUP_ONLY=0
PROFILE="terminal"
BREW_MODE="manquants"
ZSHRC_POLICY="demander"
ZSHRC_DECISION_PRISE=0
ZSHRC_DECISION_VALEUR=""
ZSHRC_EMPREINTE_DECISION=""

# Composants activés (déterminés par le profil)
DO_BREW_CLI=1
DO_BREW_CASKS_CORE=0
DO_BREW_IA=0
DO_BREW_APPS=0
DO_GIT_PLUGINS=1
DO_YAZI_FLAVORS=1
DO_CONFIGS=1

# Tableaux de déploiement
SOURCES=()
DESTINATIONS=()
AVANT=()
APRES=()

# --- Aide ---
usage() {
  cat <<'EOF'
Usage : bash scripts/setup-shell.sh [OPTIONS]

Installe les outils CLI modernes, Oh My Zsh, les plugins Zsh et déploie les
configurations Zsh, Starship, Ghostty, Yazi et bat.

Par défaut, le script s'exécute en mode simulation (--dry-run) et ne modifie rien.

Options :
  --dry-run                  Affiche les actions prévues sans rien modifier (défaut)
  --apply                    Applique réellement les opérations
  --status, --check          Exécute le diagnostic complet (lecture seule)
  --profile <nom>            Profil d'installation :
                               minimal      : configurations de base uniquement
                               terminal     : CLI + Oh My Zsh + plugins + Yazi + configs (défaut)
                               dev          : terminal + casks terminal/police
                               ia           : outils IA (config/Brewfile.ia)
                               apps         : applications macOS (config/Brewfile.apps)
                               complet      : dev + ia + apps
                               personnalise : sélection interactive des composants
  --brew-mode <mode>         manquants (défaut) | maj | selection | ignorer
  --zshrc-policy <mode>      demander (défaut) | conserver | remplacer
  --backup-only              Crée uniquement une sauvegarde de l'état actuel
  --log                      Enregistre un journal protégé (uniquement avec --apply)
  -h, --help                 Affiche cette aide

Codes de sortie :
  0 : Succès (ou simulation réussie)   1 : Erreur générale
  2 : Erreur d'arguments               3 : Prérequis ou diagnostic critique
  4 : Verrou d'exécution actif         5 : Annulé par l'utilisateur
  6 : Succès partiel (erreurs non fatales)   130 : Interruption (Ctrl+C / SIGTERM)

Exemples :
  bash scripts/setup-shell.sh --status
  bash scripts/setup-shell.sh
  bash scripts/setup-shell.sh --profile terminal --apply
  bash scripts/setup-shell.sh --profile minimal --zshrc-policy conserver --apply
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
      --status|--check)
        MODE_STATUS=1
        ;;
      --backup-only)
        MODE_BACKUP_ONLY=1
        ;;
      --log)
        ENABLE_LOG=1
        ;;
      --profile)
        if [[ $# -lt 2 || -z "${2:-}" ]]; then
          log_error "L'option --profile attend un nom de profil."
          exit "$EXIT_USAGE"
        fi
        PROFILE="$2"
        shift
        ;;
      --brew-mode)
        if [[ $# -lt 2 || -z "${2:-}" ]]; then
          log_error "L'option --brew-mode attend un mode (manquants|maj|selection|ignorer)."
          exit "$EXIT_USAGE"
        fi
        BREW_MODE="$2"
        shift
        ;;
      --zshrc-policy)
        if [[ $# -lt 2 || -z "${2:-}" ]]; then
          log_error "L'option --zshrc-policy attend une politique (demander|conserver|remplacer)."
          exit "$EXIT_USAGE"
        fi
        ZSHRC_POLICY="$2"
        shift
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
    log_error "Les options --dry-run et --apply sont incompatibles."
    exit "$EXIT_USAGE"
  fi

  if [[ "$MODE_STATUS" -eq 1 && "$SEEN_APPLY" -eq 1 ]]; then
    log_error "Les options --status/--check et --apply sont incompatibles."
    exit "$EXIT_USAGE"
  fi

  case "$BREW_MODE" in
    manquants|maj|selection|ignorer) ;;
    *)
      log_error "Mode Homebrew inconnu : $BREW_MODE (attendu : manquants|maj|selection|ignorer)"
      exit "$EXIT_USAGE"
      ;;
  esac

  case "$ZSHRC_POLICY" in
    demander|conserver|remplacer) ;;
    *)
      log_error "Politique zshrc inconnue : $ZSHRC_POLICY (attendu : demander|conserver|remplacer)"
      exit "$EXIT_USAGE"
      ;;
  esac

  appliquer_profil "$PROFILE"
}

appliquer_profil() {
  local p="$1"
  case "$p" in
    minimal)
      DO_BREW_CLI=0
      DO_BREW_CASKS_CORE=0
      DO_BREW_IA=0
      DO_BREW_APPS=0
      DO_GIT_PLUGINS=0
      DO_YAZI_FLAVORS=0
      DO_CONFIGS=1
      ;;
    terminal)
      DO_BREW_CLI=1
      DO_BREW_CASKS_CORE=0
      DO_BREW_IA=0
      DO_BREW_APPS=0
      DO_GIT_PLUGINS=1
      DO_YAZI_FLAVORS=1
      DO_CONFIGS=1
      ;;
    dev)
      DO_BREW_CLI=1
      DO_BREW_CASKS_CORE=1
      DO_BREW_IA=0
      DO_BREW_APPS=0
      DO_GIT_PLUGINS=1
      DO_YAZI_FLAVORS=1
      DO_CONFIGS=1
      ;;
    ia)
      DO_BREW_CLI=0
      DO_BREW_CASKS_CORE=0
      DO_BREW_IA=1
      DO_BREW_APPS=0
      DO_GIT_PLUGINS=0
      DO_YAZI_FLAVORS=0
      DO_CONFIGS=0
      ;;
    apps)
      DO_BREW_CLI=0
      DO_BREW_CASKS_CORE=0
      DO_BREW_IA=0
      DO_BREW_APPS=1
      DO_GIT_PLUGINS=0
      DO_YAZI_FLAVORS=0
      DO_CONFIGS=0
      ;;
    complet)
      DO_BREW_CLI=1
      DO_BREW_CASKS_CORE=1
      DO_BREW_IA=1
      DO_BREW_APPS=1
      DO_GIT_PLUGINS=1
      DO_YAZI_FLAVORS=1
      DO_CONFIGS=1
      ;;
    personnalise)
      selectionner_composants_interactif
      ;;
    *)
      log_error "Profil inconnu : $p (attendu : minimal|terminal|dev|ia|apps|complet|personnalise)"
      exit "$EXIT_USAGE"
      ;;
  esac
}

_demander_oui_non() {
  local question="$1"
  local defaut="${2:-N}"
  local rep=""
  if [[ ! -t 0 ]]; then
    if [[ "$defaut" == "O" ]]; then
      return 0
    fi
    return 1
  fi
  if ! rep="$(lire_reponse "  $question ")"; then
    return 1
  fi
  rep="${rep:-$defaut}"
  [[ "$rep" == "o" || "$rep" == "O" ]]
}

selectionner_composants_interactif() {
  if [[ ! -t 0 ]]; then
    log_warn "Profil personnalisé sans terminal interactif : bascule vers le profil 'minimal'."
    appliquer_profil "minimal"
    return 0
  fi
  echo ""
  log_info "=== Sélection personnalisée des composants ==="
  DO_BREW_CLI=0
  if _demander_oui_non "Installer les outils CLI Homebrew (config/Brewfile) ? [O/n] :" "O"; then
    DO_BREW_CLI=1
  fi
  DO_BREW_CASKS_CORE=0
  if _demander_oui_non "Installer Ghostty et JetBrainsMono Nerd Font (casks) ? [o/N] :" "N"; then
    DO_BREW_CASKS_CORE=1
  fi
  DO_BREW_IA=0
  if _demander_oui_non "Installer les outils IA (config/Brewfile.ia) ? [o/N] :" "N"; then
    DO_BREW_IA=1
  fi
  DO_BREW_APPS=0
  if _demander_oui_non "Installer les applications macOS (config/Brewfile.apps) ? [o/N] :" "N"; then
    DO_BREW_APPS=1
  fi
  DO_GIT_PLUGINS=0
  if _demander_oui_non "Installer Oh My Zsh et les 5 plugins Zsh ? [O/n] :" "O"; then
    DO_GIT_PLUGINS=1
  fi
  DO_YAZI_FLAVORS=0
  if _demander_oui_non "Installer les thèmes (flavors) Yazi Catppuccin ? [O/n] :" "O"; then
    DO_YAZI_FLAVORS=1
  fi
  DO_CONFIGS=0
  if _demander_oui_non "Déployer les fichiers de configuration (Zsh, Starship, Ghostty, Yazi, bat) ? [O/n] :" "O"; then
    DO_CONFIGS=1
  fi
}

liste_composants_actifs() {
  local liste=""
  [[ "$DO_BREW_CLI" -eq 1 ]] && liste="${liste}brew-cli,"
  [[ "$DO_BREW_CASKS_CORE" -eq 1 ]] && liste="${liste}brew-casks-core,"
  [[ "$DO_BREW_IA" -eq 1 ]] && liste="${liste}brew-ia,"
  [[ "$DO_BREW_APPS" -eq 1 ]] && liste="${liste}brew-apps,"
  [[ "$DO_GIT_PLUGINS" -eq 1 ]] && liste="${liste}git-plugins,"
  [[ "$DO_YAZI_FLAVORS" -eq 1 ]] && liste="${liste}yazi-flavors,"
  [[ "$DO_CONFIGS" -eq 1 ]] && liste="${liste}configs,"
  liste="${liste%,}"
  printf '%s' "${liste:-aucun}"
}

warn_ghostty_macos_alt() {
  local alt_name
  for alt_name in "config" "config.ghostty"; do
    local alt_path="$GHOSTTY_MACOS_ALT_DIR/$alt_name"
    if [[ -s "$alt_path" ]]; then
      log_warn "Config Ghostty alternative non vide détectée (prioritaire sur macOS) : $alt_path"
    fi
  done
}

# --- Gestion des dossiers de session (session-*) et de sauvegarde (shell-*) ---
chemin_disponible() {
  local base="$1" candidat="$1" suffixe=1
  while [[ -e "$candidat" || -L "$candidat" ]]; do
    candidat="$(printf '%s-%02d' "$base" "$suffixe")"
    suffixe=$((suffixe + 1))
  done
  printf '%s' "$candidat"
}

ensure_session_dir() {
  SESSION_DIR="$(chemin_disponible "$SESSION_DIR")"
  run mkdir -p -m 700 "$BACKUP_ROOT"
  run mkdir -m 700 "$SESSION_DIR"
  log_info "Dossier de métadonnées de session : $SESSION_DIR"
  enregistrer_etat_initial "$SESSION_DIR" "$PROFILE" "$(liste_composants_actifs)"
  SESSION_CREATED=1
}

ensure_backup_dir() {
  if [[ "$BACKUP_CREATED" -eq 1 ]]; then
    return 0
  fi
  BACKUP_DIR="$(chemin_disponible "$BACKUP_DIR")"
  if [[ "$SESSION_CREATED" -eq 1 ]]; then
    [[ -d "$SESSION_DIR" && ! -L "$SESSION_DIR" ]] || arreter "Dossier de session invalide : $SESSION_DIR"
    run mv -h -- "$SESSION_DIR" "$BACKUP_DIR"
    SESSION_DIR="$BACKUP_DIR"
  else
    run mkdir -p -m 700 "$BACKUP_ROOT"
    run mkdir -m 700 "$BACKUP_DIR"
    enregistrer_etat_initial "$BACKUP_DIR" "$PROFILE" "$(liste_composants_actifs)"
  fi
  log_info "Dossier de sauvegarde : $BACKUP_DIR"
  run ajouter_ligne "$BACKUP_DIR/manifest.tsv" $'version\tetat\trelatif\tdestination\tpermissions\tavant\tdeploie'
  BACKUP_CREATED=1
}

# --- Décision préalable sur ~/.zshrc (avant toute installation) ---
preparer_decision_zshrc() {
  if [[ "$DO_CONFIGS" -eq 0 ]]; then
    return 0
  fi

  local src="$CONFIG_DIR/zshrc"
  local dest="$HOME/.zshrc"
  local avant deploie

  verifier_parents "$dest"
  [[ -f "$src" && ! -L "$src" ]] || arreter "Source invalide : $src"

  avant="$(empreinte "$dest")"
  deploie="$(empreinte "$src")"
  ZSHRC_EMPREINTE_DECISION="$avant"

  if [[ "$avant" == "$deploie" ]]; then
    ZSHRC_DECISION_PRISE=1
    ZSHRC_DECISION_VALEUR="identique"
    return 0
  fi

  decider_action_zshrc "$dest" "$src" "$ZSHRC_POLICY"
  ZSHRC_DECISION_PRISE=1
  ZSHRC_DECISION_VALEUR="$ZSHRC_DECISION"

  if [[ "$ZSHRC_DECISION_VALEUR" == "annuler" ]]; then
    afficher_rapport_final "Opération annulée par l'utilisateur"
    exit "$EXIT_CANCEL"
  fi
}

# --- Étape 1 : Homebrew ---
etape_homebrew() {
  if [[ "$BREW_MODE" == "ignorer" ]]; then
    log_info "=== 1. Homebrew (ignoré à la demande) ==="
    return 0
  fi

  if [[ "$DO_BREW_CLI" -eq 0 && "$DO_BREW_CASKS_CORE" -eq 0 && "$DO_BREW_IA" -eq 0 && "$DO_BREW_APPS" -eq 0 ]]; then
    return 0
  fi

  log_info "=== 1. Homebrew : $(description_mode_homebrew "$BREW_MODE") ==="
  afficher_note_effets_homebrew
  local erreurs=0

  if [[ "$DO_BREW_CLI" -eq 1 || "$DO_BREW_CASKS_CORE" -eq 1 ]]; then
    traiter_brewfile "$CONFIG_DIR/Brewfile" "$BREW_MODE" "$DO_BREW_CLI" "$DO_BREW_CASKS_CORE" "$SESSION_DIR" || erreurs=$((erreurs + 1))
  fi

  if [[ "$DO_BREW_IA" -eq 1 && -f "$CONFIG_DIR/Brewfile.ia" ]]; then
    log_info "--- Groupe facultatif : Outils IA (config/Brewfile.ia) ---"
    traiter_brewfile "$CONFIG_DIR/Brewfile.ia" "$BREW_MODE" 1 1 "$SESSION_DIR" || erreurs=$((erreurs + 1))
  fi

  if [[ "$DO_BREW_APPS" -eq 1 && -f "$CONFIG_DIR/Brewfile.apps" ]]; then
    log_info "--- Groupe facultatif : Applications macOS (config/Brewfile.apps) ---"
    traiter_brewfile "$CONFIG_DIR/Brewfile.apps" "$BREW_MODE" 1 1 "$SESSION_DIR" || erreurs=$((erreurs + 1))
  fi

  return "$erreurs"
}

# --- Étape 2 : Oh My Zsh et plugins Zsh ---
etape_git_plugins() {
  if [[ "$DO_GIT_PLUGINS" -eq 0 ]]; then
    return 0
  fi

  log_info "=== 2. Oh My Zsh et plugins Zsh ==="
  local erreurs=0
  local entree nom url type_dest branche sentinelle dest
  for entree in "${GIT_REPOS_INVENTAIRE[@]}"; do
    IFS='|' read -r nom url type_dest branche sentinelle <<< "$entree"
    dest="$(resoudre_chemin_repo "$nom" "$type_dest")"
    installer_repo_git_securise "$nom" "$url" "$dest" "$branche" "$sentinelle" "$SESSION_DIR" || erreurs=$((erreurs + 1))
  done
  return "$erreurs"
}

# --- Étape 3 : Flavors Yazi ---
etape_yazi_flavors() {
  if [[ "$DO_YAZI_FLAVORS" -eq 0 ]]; then
    return 0
  fi

  log_info "=== 3. Thèmes Yazi (Catppuccin Mocha & Latte) ==="
  local erreurs=0 flavor pkg_spec target_dir
  for flavor in "${YAZI_FLAVORS_INVENTAIRE[@]}"; do
    pkg_spec="yazi-rs/flavors:$flavor"
    target_dir="$YAZI_FLAVORS_DIR/$flavor.yazi"
    if [[ -f "$target_dir/flavor.toml" ]]; then
      log_ok "Flavor Yazi déjà installé : $flavor"
      continue
    fi
    if [[ -d "$target_dir" ]]; then
      log_error "Dossier flavor Yazi incomplet ($target_dir) : flavor.toml absent."
      erreurs=$((erreurs + 1))
      continue
    fi
    if [[ "$DRY_RUN" -eq 0 ]] && ! command -v ya >/dev/null 2>&1; then
      log_error "Commande 'ya' introuvable ; impossible d'installer le flavor $flavor."
      erreurs=$((erreurs + 1))
      continue
    fi
    log_info "Installation du flavor Yazi : $flavor"
    if run ya pkg add "$pkg_spec"; then
      if [[ "$DRY_RUN" -eq 0 ]]; then
        enregistrer_ajouts_session "$SESSION_DIR" "yazi_flavor" "$flavor"
      fi
    else
      log_error "Échec de l'installation du flavor Yazi : $flavor"
      erreurs=$((erreurs + 1))
    fi
  done
  return "$erreurs"
}

# --- Étape 4 : Préparation et sauvegarde des configurations ---
preparer_copie() {
  local src="$1" dest="$2" rel_path="$3"
  local avant deploie etat perms ligne
  verifier_parents "$dest"
  [[ -f "$src" && ! -L "$src" ]] || arreter "Source invalide : $src"

  avant="$(empreinte "$dest")"
  deploie="$(empreinte "$src")"
  perms="$(permissions_fichier "$dest")"

  if [[ "$avant" == "$deploie" ]]; then
    log_ok "Déjà à jour : $dest"
    RPT_CONFIGS_OK=$((RPT_CONFIGS_OK + 1))
    return 0
  fi

  # Protection spécifique pour ~/.zshrc
  if [[ "$rel_path" == ".zshrc" ]]; then
    if [[ "$ZSHRC_DECISION_PRISE" -eq 1 ]]; then
      if [[ "$avant" != "$ZSHRC_EMPREINTE_DECISION" ]]; then
        if [[ "$ZSHRC_DECISION_VALEUR" == "conserver" ]]; then
          log_warn "Le fichier ~/.zshrc a changé depuis la décision initiale ; conservation maintenue."
          RPT_IGNORED=$((RPT_IGNORED + 1))
          return 0
        fi
        arreter "Le fichier ~/.zshrc a été modifié entre la décision initiale et le déploiement ; remplacement interrompu par sécurité."
      fi
      case "$ZSHRC_DECISION_VALEUR" in
        conserver)
          RPT_IGNORED=$((RPT_IGNORED + 1))
          return 0
          ;;
        annuler)
          afficher_rapport_final "Opération annulée par l'utilisateur"
          exit "$EXIT_CANCEL"
          ;;
        identique|remplacer) ;;
      esac
    else
      decider_action_zshrc "$dest" "$src" "$ZSHRC_POLICY"
      case "$ZSHRC_DECISION" in
        conserver)
          RPT_IGNORED=$((RPT_IGNORED + 1))
          return 0
          ;;
        annuler)
          afficher_rapport_final "Opération annulée par l'utilisateur"
          exit "$EXIT_CANCEL"
          ;;
        remplacer) ;;
      esac
    fi
  fi

  ensure_backup_dir
  etat="nouveau"
  if [[ "$avant" != "absent" ]]; then
    etat="existant"
    copier_et_verifier "$dest" "$BACKUP_DIR/fichiers/$rel_path" "$avant"
    if [[ "$DRY_RUN" -eq 1 ]]; then
      RPT_BACKUPS_PLANNED=$((RPT_BACKUPS_PLANNED + 1))
    else
      RPT_BACKUPS_DONE=$((RPT_BACKUPS_DONE + 1))
    fi
  fi

  ligne="$(printf '%s\t%s\t%s\t%s\t%s\t%s\t%s' "$MANIFEST_VERSION" "$etat" "$rel_path" "$dest" "$perms" "$avant" "$deploie")"
  run ajouter_ligne "$BACKUP_DIR/manifest.tsv" "$ligne"
  SOURCES[NB_COPIES]="$src"
  DESTINATIONS[NB_COPIES]="$dest"
  AVANT[NB_COPIES]="$avant"
  APRES[NB_COPIES]="$deploie"
  NB_COPIES=$((NB_COPIES + 1))
}

etape_configurations() {
  if [[ "$DO_CONFIGS" -eq 0 ]]; then
    return 0
  fi

  log_info "=== 4. Sauvegarde et déploiement des configurations ==="
  local entree src rel
  for entree in "${CONFIG_FILES_INVENTAIRE[@]}"; do
    IFS='|' read -r src rel _ <<< "$entree"
    preparer_copie "$CONFIG_DIR/$src" "$HOME/$rel" "$rel"
  done
  warn_ghostty_macos_alt
}

# Sauvegarde seule (--backup-only) : capture tous les fichiers gérés sans rien modifier.
executer_sauvegarde_seule() {
  log_info "=== Création d'une sauvegarde complète de l'état actuel ==="
  ensure_backup_dir

  local entree src rel dest avant perms etat ligne
  for entree in "${CONFIG_FILES_INVENTAIRE[@]}"; do
    IFS='|' read -r src rel _ <<< "$entree"
    dest="$HOME/$rel"
    verifier_parents "$dest"
    avant="$(empreinte "$dest")"
    perms="$(permissions_fichier "$dest")"
    if [[ "$avant" == "absent" ]]; then
      etat="nouveau"
      log_info "Absent (noté dans le manifeste) : $dest"
    else
      etat="existant"
      copier_et_verifier "$dest" "$BACKUP_DIR/fichiers/$rel" "$avant"
      if [[ "$DRY_RUN" -eq 1 ]]; then
        RPT_BACKUPS_PLANNED=$((RPT_BACKUPS_PLANNED + 1))
      else
        RPT_BACKUPS_DONE=$((RPT_BACKUPS_DONE + 1))
      fi
      log_ok "Sauvegardé : $dest"
    fi
    ligne="$(printf '%s\t%s\t%s\t%s\t%s\t%s\t%s' "$MANIFEST_VERSION" "$etat" "$rel" "$dest" "$perms" "$avant" "$avant")"
    run ajouter_ligne "$BACKUP_DIR/manifest.tsv" "$ligne"
  done

  local somme="empreinte_simulee"
  if [[ "$DRY_RUN" -eq 0 ]]; then
    somme="$(empreinte "$BACKUP_DIR/manifest.tsv")"
  fi
  run ajouter_ligne "$BACKUP_DIR/manifest.sha256" "$somme"

  if [[ "$DRY_RUN" -eq 1 ]]; then
    afficher_rapport_final "Simulation de sauvegarde réussie"
  else
    log_ok "Sauvegarde créée dans : $BACKUP_DIR"
    afficher_rapport_final "Sauvegarde terminée avec succès"
  fi
}

# --- Point d'entrée ---
main() {
  parse_args "$@"

  local besoin_brew=0 besoin_git=0
  if [[ "$BREW_MODE" != "ignorer" && ( "$DO_BREW_CLI" -eq 1 || "$DO_BREW_CASKS_CORE" -eq 1 || "$DO_BREW_IA" -eq 1 || "$DO_BREW_APPS" -eq 1 ) ]]; then
    besoin_brew=1
  fi
  if [[ "$DO_GIT_PLUGINS" -eq 1 ]]; then
    besoin_git=1
  fi

  if [[ "$MODE_STATUS" -eq 1 ]]; then
    if executer_diagnostic_complet "$besoin_brew" "$besoin_git" "$DO_CONFIGS"; then
      exit "$EXIT_OK"
    else
      exit "$EXIT_PREREQ"
    fi
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_info "Mode SIMULATION actif (--dry-run par défaut). Profil : $PROFILE."
  else
    log_info "Mode APPLICATION actif (--apply). Profil : $PROFILE."
  fi

  verifier_contexte

  if [[ "$MODE_BACKUP_ONLY" -eq 1 ]]; then
    if [[ "$DRY_RUN" -eq 0 ]]; then
      acquerir_verrou "setup-shell ($PROFILE)"
      init_log_file "setup-shell"
    fi
    executer_sauvegarde_seule
    exit "$EXIT_OK"
  fi

  # Diagnostic bloquant avant toute modification réelle
  local mode_controle=strict
  if [[ "$DRY_RUN" -eq 1 ]]; then
    mode_controle=plan
  fi
  if ! executer_diagnostic_complet "$besoin_brew" "$besoin_git" "$DO_CONFIGS" "$mode_controle"; then
    log_error "Des erreurs critiques empêchent la poursuite de l'opération."
    afficher_rapport_final "Échec : prérequis critiques non satisfaits"
    exit "$EXIT_PREREQ"
  fi

  if [[ "$DRY_RUN" -eq 0 ]]; then
    acquerir_verrou "setup-shell ($PROFILE)"
    init_log_file "setup-shell"
  fi

  # Décider du sort de ~/.zshrc avant toute installation Homebrew/Git/Yazi
  preparer_decision_zshrc

  # Si --apply et des opérations Homebrew/Git/Yazi sont prévues, initialiser un
  # dossier de session isolé (session-*, hors glob shell-*) pour enregistrer
  # l'état initial et les ajouts sans créer de manifeste avant l'étape 4.
  if [[ "$DRY_RUN" -eq 0 && ( "$besoin_brew" -eq 1 || "$besoin_git" -eq 1 || "$DO_YAZI_FLAVORS" -eq 1 ) ]]; then
    ensure_session_dir
  fi

  local err_etapes=0
  etape_homebrew || err_etapes=$((err_etapes + 1))
  etape_git_plugins || err_etapes=$((err_etapes + 1))
  etape_yazi_flavors || err_etapes=$((err_etapes + 1))
  etape_configurations

  # Sceller le manifeste puis appliquer les remplacements atomiques
  if [[ "$BACKUP_CREATED" -eq 1 ]]; then
    local somme="empreinte_simulee"
    if [[ "$DRY_RUN" -eq 0 ]]; then
      somme="$(empreinte "$BACKUP_DIR/manifest.tsv")"
    fi
    run ajouter_ligne "$BACKUP_DIR/manifest.sha256" "$somme"

    if [[ "$NB_COPIES" -eq 0 ]]; then
      enregistrer_marqueur_session_sans_config "$BACKUP_DIR" "$PROFILE"
    fi

    local i mode_cible
    for ((i = 0; i < NB_COPIES; i++)); do
      mode_cible=""
      if [[ "${DESTINATIONS[i]}" == "$HOME/.zshrc" ]]; then
        mode_cible="600"
      fi
      remplacer "${SOURCES[i]}" "${DESTINATIONS[i]}" "${AVANT[i]}" "${APRES[i]}" "$mode_cible"
      if [[ "$DRY_RUN" -eq 1 ]]; then
        RPT_CONFIGS_TO_DEPLOY=$((RPT_CONFIGS_TO_DEPLOY + 1))
      else
        RPT_CONFIGS_DEPLOYED=$((RPT_CONFIGS_DEPLOYED + 1))
      fi
    done
  elif [[ "$SESSION_CREATED" -eq 1 ]]; then
    enregistrer_marqueur_session_sans_config "$SESSION_DIR" "$PROFILE"
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    if [[ "$err_etapes" -gt 0 || "$RPT_ERRORS" -gt 0 ]]; then
      afficher_rapport_final "Simulation terminée avec erreurs"
      exit "$EXIT_PARTIAL"
    fi
    if [[ "$PREREQUIS_MANQUANTS" -gt 0 ]]; then
      afficher_rapport_final "Simulation indicative terminée — application bloquée par les prérequis"
      log_warn "Corrige les prérequis puis relance la simulation avant toute application."
      exit "$EXIT_PREREQ"
    fi
    afficher_rapport_final "Simulation réussie (aucune modification)"
    log_info "Pour appliquer réellement : bash scripts/setup-shell.sh --profile $PROFILE --apply"
    exit "$EXIT_OK"
  fi

  if [[ "$err_etapes" -gt 0 || "$RPT_ERRORS" -gt 0 ]]; then
    afficher_rapport_final "Succès partiel (vérifie les erreurs ci-dessus)"
    exit "$EXIT_PARTIAL"
  fi

  if [[ "$BACKUP_CREATED" -eq 1 ]]; then
    if [[ "$NB_COPIES" -eq 0 ]]; then
      log_info "Historique de session enregistré (aucune configuration modifiée) : $BACKUP_DIR"
    else
      log_info "Sauvegarde horodatée : $BACKUP_DIR"
    fi
  elif [[ "$SESSION_CREATED" -eq 1 ]]; then
    log_info "Historique de session enregistré (aucune configuration modifiée) : $SESSION_DIR"
  fi
  log_info "Ouvre une nouvelle fenêtre Ghostty (ou exécute 'exec zsh') pour charger la configuration."
  afficher_rapport_final "Succès complet"
  exit "$EXIT_OK"
}

main "$@"
