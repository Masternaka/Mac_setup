# ==============================================================================
# Bibliothèque : scripts/lib/verrou.inc
# Objectif     : Protection contre les exécutions simultanées (compatible macOS
#                et Bash 3.2, basée sur mkdir atomique).
# Comportement :
#   - Aucun verrou persistant ni écriture en mode simulation ou diagnostic.
#   - Enregistre le PID, l'opération et l'horodatage dans le verrou.
#   - Détecte les verrous abandonnés (processus inexistant).
#   - Ne supprime jamais un verrou appartenant à un autre processus actif.
#   - Gère proprement EXIT, INT (Ctrl+C) et TERM.
# ==============================================================================

LOCK_DIR=""
LOCK_ACQUIRED=0
LOCK_OWNER_PID="$$"
TEMP_PATHS_TO_CLEAN=()

enregistrer_temp() {
  local chemin="$1"
  if [[ -n "$chemin" ]]; then
    TEMP_PATHS_TO_CLEAN+=("$chemin")
  fi
}

nettoyer_temps() {
  local count="${#TEMP_PATHS_TO_CLEAN[@]}"
  if [[ "$count" -eq 0 ]]; then
    return 0
  fi
  local i chemin
  for ((i = 0; i < count; i++)); do
    chemin="${TEMP_PATHS_TO_CLEAN[i]}"
    if [[ -n "$chemin" && -e "$chemin" ]]; then
      if [[ -d "$chemin" && ! -L "$chemin" ]]; then
        rmdir "$chemin" 2>/dev/null || true
      elif [[ -f "$chemin" || -L "$chemin" ]]; then
        unlink "$chemin" 2>/dev/null || true
      fi
    fi
  done
  TEMP_PATHS_TO_CLEAN=()
}

_lire_pid_verrou() {
  local info_file="$1/owner"
  if [[ -f "$info_file" && ! -L "$info_file" ]]; then
    local ligne
    while IFS= read -r ligne || [[ -n "$ligne" ]]; do
      case "$ligne" in
        pid=*)
          printf '%s' "${ligne#pid=}"
          return 0
          ;;
      esac
    done < "$info_file"
  fi
  return 1
}

_lire_operation_verrou() {
  local info_file="$1/owner"
  if [[ -f "$info_file" && ! -L "$info_file" ]]; then
    local ligne
    while IFS= read -r ligne || [[ -n "$ligne" ]]; do
      case "$ligne" in
        operation=*)
          printf '%s' "${ligne#operation=}"
          return 0
          ;;
      esac
    done < "$info_file"
  fi
  printf '%s' "inconnue"
}

_processus_actif() {
  local pid="$1"
  if [[ -z "$pid" || ! "$pid" =~ ^[0-9]+$ ]]; then
    return 1
  fi
  kill -0 "$pid" 2>/dev/null
}

acquerir_verrou() {
  local operation="${1:-operation}"

  # En mode simulation, ne rien écrire sur le système.
  if [[ "${DRY_RUN:-1}" -eq 1 ]]; then
    return 0
  fi

  local base_dir="${BACKUP_ROOT:-$HOME/.mac-setup-backups}"
  if [[ -L "$base_dir" ]]; then
    log_error "Le dossier de sauvegarde est un lien symbolique (refusé) : $base_dir"
    exit "${EXIT_LOCK:-4}"
  fi

  mkdir -p -m 700 "$base_dir"
  LOCK_DIR="$base_dir/.mac-setup.lock"

  if mkdir -m 700 "$LOCK_DIR" 2>/dev/null; then
    _ecrire_info_verrou "$operation"
    LOCK_ACQUIRED=1
    installer_pieges_verrou
    return 0
  fi

  # Un verrou existe déjà : vérifier s'il est actif ou abandonné.
  if [[ -L "$LOCK_DIR" ]]; then
    log_error "Verrou invalide (lien symbolique détecté) : $LOCK_DIR"
    exit "${EXIT_LOCK:-4}"
  fi

  local pid_existant="" op_existante=""
  pid_existant="$(_lire_pid_verrou "$LOCK_DIR" 2>/dev/null || true)"
  op_existante="$(_lire_operation_verrou "$LOCK_DIR" 2>/dev/null || true)"

  if [[ -n "$pid_existant" ]] && _processus_actif "$pid_existant"; then
    log_error "Une autre opération Mac_setup est déjà en cours (PID $pid_existant, opération : $op_existante)."
    log_info "Attends la fin de l'opération en cours avant de relancer."
    exit "${EXIT_LOCK:-4}"
  fi

  # Verrou abandonné : processus inexistant ou fichier owner absent après délai.
  log_warn "Verrou abandonné détecté (PID ${pid_existant:-inconnu}, opération : $op_existante). Nettoyage sécurisé..."
  if [[ -f "$LOCK_DIR/owner" && ! -L "$LOCK_DIR/owner" ]]; then
    unlink "$LOCK_DIR/owner" 2>/dev/null || true
  fi
  if ! rmdir "$LOCK_DIR" 2>/dev/null; then
    log_error "Impossible de nettoyer le verrou abandonné : $LOCK_DIR"
    log_info "Vérifie manuellement son contenu avant de réessayer."
    exit "${EXIT_LOCK:-4}"
  fi

  if mkdir -m 700 "$LOCK_DIR" 2>/dev/null; then
    _ecrire_info_verrou "$operation"
    LOCK_ACQUIRED=1
    installer_pieges_verrou
    return 0
  fi

  log_error "Impossible d'acquérir le verrou après nettoyage (concurrence détectée)."
  exit "${EXIT_LOCK:-4}"
}

_ecrire_info_verrou() {
  local operation="$1"
  local horodatage
  horodatage="$(date '+%Y-%m-%dT%H:%M:%S%z')"
  (
    umask 077
    printf 'pid=%s\noperation=%s\ndate=%s\n' "$LOCK_OWNER_PID" "$operation" "$horodatage" > "$LOCK_DIR/owner"
  )
}

liberer_verrou() {
  nettoyer_temps

  if [[ "$LOCK_ACQUIRED" -ne 1 || -z "$LOCK_DIR" ]]; then
    return 0
  fi

  if [[ -d "$LOCK_DIR" && ! -L "$LOCK_DIR" ]]; then
    local pid_actuel=""
    pid_actuel="$(_lire_pid_verrou "$LOCK_DIR" 2>/dev/null || true)"
    # Protection absolue : ne jamais supprimer le verrou d'un autre processus.
    if [[ "$pid_actuel" == "$LOCK_OWNER_PID" ]]; then
      if [[ -f "$LOCK_DIR/owner" && ! -L "$LOCK_DIR/owner" ]]; then
        unlink "$LOCK_DIR/owner" 2>/dev/null || true
      fi
      rmdir "$LOCK_DIR" 2>/dev/null || true
    fi
  fi

  LOCK_ACQUIRED=0
}

_gerer_interruption() {
  local sig="$1"
  echo "" >&2
  log_warn "Opération interrompue par le signal $sig."
  liberer_verrou
  exit "${EXIT_INTERRUPT:-130}"
}

installer_pieges_verrou() {
  trap 'liberer_verrou' EXIT
  trap '_gerer_interruption INT' INT
  trap '_gerer_interruption TERM' TERM
}

verifier_verrou_lecture_seule() {
  local base_dir="${BACKUP_ROOT:-$HOME/.mac-setup-backups}"
  local lock_path="$base_dir/.mac-setup.lock"
  if [[ ! -e "$lock_path" ]]; then
    return 0
  fi
  if [[ -L "$lock_path" ]]; then
    log_warn "Verrou suspect (lien symbolique) : $lock_path"
    return 1
  fi
  local pid_existant="" op_existante=""
  pid_existant="$(_lire_pid_verrou "$lock_path" 2>/dev/null || true)"
  op_existante="$(_lire_operation_verrou "$lock_path" 2>/dev/null || true)"
  if [[ -n "$pid_existant" ]] && _processus_actif "$pid_existant"; then
    log_warn "Opération Mac_setup actuellement active (PID $pid_existant, opération : $op_existante)"
    return 1
  else
    log_warn "Verrou abandonné détecté (PID ${pid_existant:-inconnu}, opération : $op_existante) — sera nettoyé au prochain --apply"
    return 2
  fi
}
