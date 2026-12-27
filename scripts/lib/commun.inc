# ==============================================================================
# Bibliothèque : scripts/lib/commun.inc
# Objectif     : Socle commun (couleurs, journalisation, run(), codes de sortie,
#                compteurs, rapport final et journal persistant facultatif).
# Compatibilité: macOS Bash 3.2+, set -euo pipefail.
# ==============================================================================

# --- Codes de sortie cohérents ---
EXIT_OK=0
EXIT_ERR=1
EXIT_USAGE=2
EXIT_PREREQ=3
EXIT_LOCK=4
EXIT_CANCEL=5
EXIT_PARTIAL=6
EXIT_INTERRUPT=130

# --- État global par défaut ---
DRY_RUN="${DRY_RUN:-1}"
LOG_FILE="${LOG_FILE:-}"
ENABLE_LOG="${ENABLE_LOG:-0}"
START_EPOCH="$(date +%s)"

# --- Compteurs de rapport ---
RPT_BREW_PRESENT=0
RPT_BREW_INSTALLED=0
RPT_BREW_TO_INSTALL=0
RPT_BREW_UPGRADED=0
RPT_BREW_OUTDATED=0
RPT_BREW_SKIPPED=0
RPT_BREW_FAILED=0
RPT_PLUGINS_OK=0
RPT_PLUGINS_UPDATED=0
RPT_PLUGINS_TO_DO=0
RPT_PLUGINS_SKIPPED=0
RPT_CONFIGS_OK=0
RPT_CONFIGS_DEPLOYED=0
RPT_CONFIGS_TO_DEPLOY=0
RPT_BACKUPS_DONE=0
RPT_BACKUPS_PLANNED=0
RPT_IGNORED=0
RPT_WARNINGS=0
RPT_ERRORS=0

# --- Initialisation des couleurs (désactivées hors terminal ou si NO_COLOR) ---
init_colors() {
  if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-dumb}" != "dumb" ]]; then
    C_RESET=$'\033[0m'
    C_BOLD=$'\033[1m'
    C_DIM=$'\033[2m'
    C_BLUE=$'\033[0;34m'
    C_CYAN=$'\033[0;36m'
    C_GREEN=$'\033[0;32m'
    C_YELLOW=$'\033[0;33m'
    C_RED=$'\033[0;31m'
  else
    C_RESET=""
    C_BOLD=""
    C_DIM=""
    C_BLUE=""
    C_CYAN=""
    C_GREEN=""
    C_YELLOW=""
    C_RED=""
  fi
}

init_colors

# --- Journalisation persistante facultative (réservée au mode réel) ---
# Ne jamais écrire sur le système en mode simulation ou diagnostic.
init_log_file() {
  local prefixe="${1:-mac-setup}"
  if [[ "$DRY_RUN" -eq 1 || "$ENABLE_LOG" -ne 1 ]]; then
    LOG_FILE=""
    return 0
  fi

  local log_dir="${BACKUP_ROOT:-$HOME/.mac-setup-backups}/logs"
  if [[ -L "$log_dir" ]]; then
    log_warn "Dossier de journaux lié refusé : $log_dir (journalisation fichier désactivée)."
    LOG_FILE=""
    return 0
  fi
  (umask 077 && mkdir -p "$log_dir")
  LOG_FILE="$log_dir/${prefixe}-$(date +%Y%m%d_%H%M%S)-$$.log"
  (umask 077 && : > "$LOG_FILE")
  log_info "Journal d'exécution : $LOG_FILE"
}

# Masque les motifs potentiellement sensibles avant écriture dans le journal.
sanitiser_texte_log() {
  printf '%s' "$1" | sed -E \
    -e 's/([A-Za-z0-9_]*(TOKEN|SECRET|PASSWORD|PASSWD|API_KEY|APIKEY|AUTH|KEY|CREDENTIAL)[A-Za-z0-9_]*[[:space:]]*=[[:space:]]*)[^[:space:]]+/\1[MASQUÉ]/Ig' \
    -e 's/(Bearer[[:space:]]+)[A-Za-z0-9._-]+/\1[MASQUÉ]/Ig' \
    -e 's/(ghp_|gho_|github_pat_|sk-|AIza)[A-Za-z0-9._-]+/[MASQUÉ]/g'
}

_ecrire_log() {
  local niveau="$1"
  shift
  if [[ -n "${LOG_FILE:-}" && "$DRY_RUN" -eq 0 && -w "$LOG_FILE" ]]; then
    local horodatage msg
    horodatage="$(date '+%Y-%m-%d %H:%M:%S')"
    msg="$(sanitiser_texte_log "$*")"
    printf '%s [%s] %s\n' "$horodatage" "$niveau" "$msg" >> "$LOG_FILE"
  fi
}

log_info() {
  printf '%s[INFO]%s %s\n' "$C_BLUE" "$C_RESET" "$*"
  _ecrire_log "INFO" "$*"
}

log_ok() {
  printf '%s[OK]%s %s\n' "$C_GREEN" "$C_RESET" "$*"
  _ecrire_log "OK" "$*"
}

log_warn() {
  RPT_WARNINGS=$((RPT_WARNINGS + 1))
  printf '%s[WARN]%s %s\n' "$C_YELLOW" "$C_RESET" "$*"
  _ecrire_log "WARN" "$*"
}

log_error() {
  RPT_ERRORS=$((RPT_ERRORS + 1))
  printf '%s[ERREUR]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2
  _ecrire_log "ERREUR" "$*"
}

arreter() {
  log_error "$*"
  exit "$EXIT_ERR"
}

# --- Enveloppe d'exécution centralisée ---
run() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_info "[SIMULATION] $*"
    return 0
  fi
  "$@"
}

description_mode_homebrew() {
  case "$1" in
    manquants) printf '%s' "Installer uniquement les logiciels manquants" ;;
    maj) printf '%s' "Mettre à jour les logiciels du profil déjà installés" ;;
    selection) printf '%s' "Choisir les logiciels manquants à installer un par un" ;;
    ignorer) printf '%s' "Ignorer Homebrew" ;;
    *) printf '%s' "Mode inconnu" ;;
  esac
}

# --- Formatage de durée HH:MM:SS ---
formater_duree() {
  local total="$1"
  local h m s
  h=$((total / 3600))
  m=$(((total % 3600) / 60))
  s=$((total % 60))
  printf '%02d:%02d:%02d' "$h" "$m" "$s"
}

# --- Largeur adaptative pour petits terminaux ---
largeur_separateur() {
  local cols="${COLUMNS:-}"
  if [[ -z "$cols" ]] && [[ -t 1 ]] && command -v tput >/dev/null 2>&1; then
    cols="$(tput cols 2>/dev/null || echo 56)"
  fi
  if [[ -z "$cols" || ! "$cols" =~ ^[0-9]+$ ]]; then
    cols=56
  fi
  if [[ "$cols" -gt 56 ]]; then
    cols=56
  elif [[ "$cols" -lt 36 ]]; then
    cols=36
  fi
  printf '%s' "$cols"
}

ligne_horizontale() {
  local car="${1:-═}"
  local n
  n="$(largeur_separateur)"
  local i out=""
  for ((i = 0; i < n; i++)); do
    out="${out}${car}"
  done
  printf '%s\n' "$out"
}

# --- Rapport final structuré ---
afficher_rapport_final() {
  local statut_label="$1"
  local mode_label
  if [[ "$DRY_RUN" -eq 1 ]]; then
    mode_label="SIMULATION"
  else
    mode_label="APPLICATION"
  fi

  local fin duree
  fin="$(date +%s)"
  duree="$(formater_duree "$((fin - START_EPOCH))")"

  echo ""
  printf '%s%s%s\n' "$C_BOLD" "$(ligne_horizontale '═')" "$C_RESET"
  printf '%s              RAPPORT FINAL%s\n' "$C_BOLD" "$C_RESET"
  printf '%s%s%s\n' "$C_BOLD" "$(ligne_horizontale '═')" "$C_RESET"
  echo ""
  printf '  %-24s: %s\n' "Mode" "$mode_label"
  printf '  %-24s: %s\n' "Durée" "$duree"
  echo ""
  if [[ $((RPT_BREW_PRESENT + RPT_BREW_INSTALLED + RPT_BREW_TO_INSTALL + RPT_BREW_UPGRADED + RPT_BREW_OUTDATED + RPT_BREW_SKIPPED + RPT_BREW_FAILED)) -gt 0 ]]; then
    printf '  %-24s: %d\n' "Logiciels présents" "$RPT_BREW_PRESENT"
    if [[ "$DRY_RUN" -eq 1 ]]; then
      printf '  %-24s: %d\n' "Logiciels à installer" "$RPT_BREW_TO_INSTALL"
      if [[ "$RPT_BREW_OUTDATED" -gt 0 ]]; then
        printf '  %-24s: %d\n' "Mises à jour prévues" "$RPT_BREW_OUTDATED"
      fi
    else
      printf '  %-24s: %d\n' "Logiciels installés" "$RPT_BREW_INSTALLED"
      if [[ "$RPT_BREW_UPGRADED" -gt 0 ]]; then
        printf '  %-24s: %d\n' "Logiciels mis à jour" "$RPT_BREW_UPGRADED"
      fi
    fi
    if [[ "$RPT_BREW_FAILED" -gt 0 ]]; then
      printf '  %-24s: %d\n' "Échecs Homebrew" "$RPT_BREW_FAILED"
    fi
  fi
  if [[ $((RPT_PLUGINS_OK + RPT_PLUGINS_UPDATED + RPT_PLUGINS_TO_DO + RPT_PLUGINS_SKIPPED)) -gt 0 ]]; then
    printf '  %-24s: %d\n' "Plugins vérifiés" "$RPT_PLUGINS_OK"
    if [[ "$DRY_RUN" -eq 1 && "$RPT_PLUGINS_TO_DO" -gt 0 ]]; then
      printf '  %-24s: %d\n' "Plugins à installer/MAJ" "$RPT_PLUGINS_TO_DO"
    elif [[ "$DRY_RUN" -eq 0 && "$RPT_PLUGINS_UPDATED" -gt 0 ]]; then
      printf '  %-24s: %d\n' "Plugins installés/MAJ" "$RPT_PLUGINS_UPDATED"
    fi
  fi
  if [[ $((RPT_CONFIGS_OK + RPT_CONFIGS_DEPLOYED + RPT_CONFIGS_TO_DEPLOY)) -gt 0 ]]; then
    if [[ "$DRY_RUN" -eq 1 ]]; then
      printf '  %-24s: %d\n' "Configs à jour" "$RPT_CONFIGS_OK"
      printf '  %-24s: %d\n' "Configs à déployer" "$RPT_CONFIGS_TO_DEPLOY"
      printf '  %-24s: %d\n' "Fichiers à sauvegarder" "$RPT_BACKUPS_PLANNED"
    else
      printf '  %-24s: %d\n' "Configs à jour" "$RPT_CONFIGS_OK"
      printf '  %-24s: %d\n' "Configs déployées" "$RPT_CONFIGS_DEPLOYED"
      printf '  %-24s: %d\n' "Fichiers sauvegardés" "$RPT_BACKUPS_DONE"
    fi
  fi
  if [[ $((RPT_IGNORED + RPT_BREW_SKIPPED + RPT_PLUGINS_SKIPPED)) -gt 0 ]]; then
    printf '  %-24s: %d\n' "Éléments ignorés" "$((RPT_IGNORED + RPT_BREW_SKIPPED + RPT_PLUGINS_SKIPPED))"
  fi
  echo ""
  printf '  %-24s: %d\n' "Avertissements" "$RPT_WARNINGS"
  printf '  %-24s: %d\n' "Erreurs" "$RPT_ERRORS"
  echo ""
  printf '  %-24s: %s\n' "Résultat" "$statut_label"
  if [[ -n "${LOG_FILE:-}" ]]; then
    printf '  %-24s: %s\n' "Journal" "$LOG_FILE"
  fi
  echo ""
  printf '%s%s%s\n' "$C_BOLD" "$(ligne_horizontale '═')" "$C_RESET"
}

# --- Lecture sécurisée d'une entrée utilisateur (sans boucle infinie sur EOF) ---
lire_reponse() {
  local invite="$1"
  local valeur=""
  if [[ ! -t 0 ]]; then
    return 1
  fi
  printf '%s' "$invite" >&2
  if ! IFS= read -r valeur; then
    echo "" >&2
    return 1
  fi
  printf '%s' "$valeur"
  return 0
}
