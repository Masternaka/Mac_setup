#!/usr/bin/env bash
# ==============================================================================
# Script      : rollback-shell.sh
# Objectif    : Restaurer les fichiers de configuration (~/.zshrc,
#               ~/.config/starship.toml, ~/.config/starship-latte.toml,
#               ~/.config/ghostty/config, ~/.config/yazi/*, ~/.config/bat/config)
#               à partir d'une sauvegarde créée par scripts/setup-shell.sh.
#
# Cible       : macOS (Apple Silicon et Intel), compatible Bash 3.2+.
# Prérequis   : Un dossier de sauvegarde horodaté dans ~/.mac-setup-backups/
#               contenant un fichier manifest.tsv.
#
# Options     :
#   --dry-run            Mode simulation par défaut (affiche les actions sans rien modifier)
#   --apply              Applique réellement la restauration
#   --backup <chemin>    Spécifie un dossier de sauvegarde précis (défaut : le plus récent)
#   -h, --help           Affiche cette aide
#
# Effets sur le système (uniquement avec --apply) :
#   - Restaure chaque fichier marqué "existant" dans manifest.tsv depuis la sauvegarde
#   - Retire chaque fichier marqué "nouveau" (créé par setup-shell.sh), uniquement
#     s'il se situe sous $HOME
#   - Ne désinstalle pas les formules Homebrew ni ~/.oh-my-zsh
# ==============================================================================

set -euo pipefail

# --- Constantes ---
BACKUP_ROOT="$HOME/.mac-setup-backups"
TARGET_BACKUP=""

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
Usage : bash rollback/rollback-shell.sh [OPTIONS]

Restaure les fichiers de configuration sauvegardés par scripts/setup-shell.sh.
Par défaut, le script s'exécute en mode simulation (--dry-run) et ne modifie rien.

Options :
  --dry-run            Affiche les actions prévues sans rien modifier (défaut)
  --apply              Applique réellement la restauration
  --backup <chemin>    Dossier de sauvegarde à restaurer (défaut : le plus récent)
  -h, --help           Affiche cette aide

Exemples :
  bash rollback/rollback-shell.sh
  bash rollback/rollback-shell.sh --apply
  bash rollback/rollback-shell.sh --backup "$HOME/.mac-setup-backups/shell-20261211_154500" --apply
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
      --backup)
        if [[ $# -lt 2 || -z "${2:-}" ]]; then
          log_error "L'option --backup attend un chemin de dossier."
          exit 2
        fi
        TARGET_BACKUP="$2"
        shift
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

# --- Sélection de la sauvegarde ---
resolve_backup_dir() {
  if [[ -z "$TARGET_BACKUP" ]]; then
    if [[ ! -d "$BACKUP_ROOT" ]]; then
      log_error "Aucun dossier de sauvegarde trouvé dans $BACKUP_ROOT."
      exit 1
    fi

    local latest=""
    local candidate
    for candidate in "$BACKUP_ROOT"/shell-*; do
      if [[ -d "$candidate" ]]; then
        latest="$candidate"
      fi
    done

    if [[ -z "$latest" ]]; then
      log_error "Aucune sauvegarde shell-* trouvée dans $BACKUP_ROOT."
      exit 1
    fi
    TARGET_BACKUP="$latest"
  fi

  if [[ ! -d "$TARGET_BACKUP" ]]; then
    log_error "Dossier de sauvegarde introuvable : $TARGET_BACKUP"
    exit 1
  fi

  if [[ ! -f "$TARGET_BACKUP/manifest.tsv" ]]; then
    log_error "Fichier manifest.tsv introuvable dans : $TARGET_BACKUP"
    exit 1
  fi

  log_info "Sauvegarde sélectionnée : $TARGET_BACKUP"
}

# --- Restauration ---
restore_from_manifest() {
  if [[ -z "${HOME:-}" || ! -d "$HOME" ]]; then
    log_error "Variable HOME invalide ou dossier utilisateur introuvable."
    exit 1
  fi

  local manifest="$TARGET_BACKUP/manifest.tsv"
  local line_num=0
  local etat rel_path dest

  while IFS=$'\t' read -r etat rel_path dest; do
    line_num=$((line_num + 1))
    if [[ "$line_num" -eq 1 && "$etat" == "etat" ]]; then
      continue
    fi

    if [[ -z "$etat" || -z "$rel_path" || -z "$dest" ]]; then
      log_warn "Ligne $line_num ignorée (incomplète)."
      continue
    fi

    case "$rel_path" in
      /*|*../*|*/..|..)
        log_error "Chemin relatif invalide dans manifest.tsv (ligne $line_num) : $rel_path"
        exit 1
        ;;
    esac

    case "$dest" in
      *../*|*/..|..|*/)
        log_error "Destination invalide dans manifest.tsv (ligne $line_num) : $dest"
        exit 1
        ;;
      "$HOME"/*) ;;
      *)
        log_error "Destination hors de \$HOME refusée par sécurité : $dest"
        exit 1
        ;;
    esac

    if [[ -d "$dest" && ! -L "$dest" ]]; then
      log_error "La destination est un dossier alors qu'un fichier est attendu : $dest"
      exit 1
    fi

    if [[ "$etat" == "existant" ]]; then
      local saved_file="$TARGET_BACKUP/fichiers/$rel_path"
      if [[ ! -e "$saved_file" && ! -L "$saved_file" ]]; then
        log_warn "Fichier sauvegardé introuvable, ignoré : $saved_file"
        continue
      fi

      local dest_parent
      dest_parent="$(dirname "$dest")"
      if [[ ! -d "$dest_parent" ]]; then
        run mkdir -p "$dest_parent"
      fi

      if [[ -L "$dest" ]]; then
        log_info "Suppression du lien symbolique existant : $dest"
        run unlink "$dest"
      elif [[ -L "$saved_file" && -f "$dest" ]]; then
        log_info "Remplacement du fichier par le lien sauvegardé : $dest"
        run rm "$dest"
      fi

      log_info "Restauration : $saved_file -> $dest"
      run cp -pP "$saved_file" "$dest"

    elif [[ "$etat" == "nouveau" ]]; then
      if [[ -L "$dest" ]]; then
        log_info "Suppression du lien créé par setup-shell.sh : $dest"
        run unlink "$dest"
      elif [[ -f "$dest" ]]; then
        log_info "Suppression du fichier créé par setup-shell.sh : $dest"
        run rm "$dest"
      else
        log_ok "Déjà absent : $dest"
      fi

    else
      log_warn "État inconnu à la ligne $line_num : $etat"
    fi
  done < "$manifest"
}

# --- Bilan ---
print_summary() {
  echo ""
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_info "=== Fin de la simulation (aucune modification effectuée) ==="
    log_info "Pour restaurer réellement : bash rollback/rollback-shell.sh --backup \"$TARGET_BACKUP\" --apply"
  else
    log_ok "=== Restauration terminée ==="
    log_info "La sauvegarde est conservée dans : $TARGET_BACKUP"
    log_info "Note : les formules Homebrew et ~/.oh-my-zsh ne sont pas désinstallés automatiquement."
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

  resolve_backup_dir
  restore_from_manifest
  print_summary
}

main "$@"
