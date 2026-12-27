# ==============================================================================
# Bibliothèque : scripts/lib/verrou.inc
# Objectif     : Protection contre les exécutions simultanées (compatible macOS
#                et Bash 3.2, basée sur mkdir atomique).
# Comportement :
#   - Aucun verrou persistant ni écriture en mode simulation ou diagnostic.
#   - Écrit atomiquement le PID, l'opération et l'horodatage dans owner.
#   - Attend brièvement si owner est absent/incomplet, puis conserve le verrou
#     et sort avec le code 4 si le propriétaire reste inconnu.
#   - Sérialise la reprise d'un verrou abandonné (PID mort) via un verrou de
#     reprise atomique avec revérification du PID.
#   - Ne supprime jamais un verrou appartenant à un autre processus actif.
#   - Gère proprement EXIT, INT (Ctrl+C) et TERM.
# ==============================================================================

LOCK_DIR=""
LOCK_ACQUIRED=0
LOCK_OWNER_PID="$$"
LOCK_RECOVERY_DIR=""
LOCK_RECOVERY_ACQUIRED=0
LOCK_OWNER_WAIT_ATTEMPTS="${LOCK_OWNER_WAIT_ATTEMPTS:-5}"
LOCK_OWNER_WAIT_DELAY="${LOCK_OWNER_WAIT_DELAY:-0.1}"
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
    local ligne valeur
    while IFS= read -r ligne || [[ -n "$ligne" ]]; do
      case "$ligne" in
        pid=*)
          valeur="${ligne#pid=}"
          if [[ "$valeur" =~ ^[0-9]+$ ]]; then
            printf '%s' "$valeur"
            return 0
          fi
          return 1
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

_ecrire_info_verrou() {
  local operation="$1"
  local horodatage tmp_owner
  horodatage="$(date '+%Y-%m-%dT%H:%M:%S%z')"
  tmp_owner="$LOCK_DIR/owner.tmp.$LOCK_OWNER_PID"
  if ! (
    umask 077
    printf 'pid=%s\noperation=%s\ndate=%s\n' "$LOCK_OWNER_PID" "$operation" "$horodatage" > "$tmp_owner"
  ); then
    unlink "$tmp_owner" 2>/dev/null || true
    return 1
  fi
  if ! mv -f "$tmp_owner" "$LOCK_DIR/owner" 2>/dev/null; then
    unlink "$tmp_owner" 2>/dev/null || true
    return 1
  fi
  return 0
}

_liberer_verrou_reprise() {
  if [[ "$LOCK_RECOVERY_ACQUIRED" -eq 1 && -n "$LOCK_RECOVERY_DIR" ]]; then
    if [[ -d "$LOCK_RECOVERY_DIR" && ! -L "$LOCK_RECOVERY_DIR" ]]; then
      rmdir "$LOCK_RECOVERY_DIR" 2>/dev/null || true
    fi
    LOCK_RECOVERY_ACQUIRED=0
  fi
}

# Attend brièvement que le fichier owner apparaisse et contienne un PID valide.
# Codes de retour :
#   0 : propriétaire valide trouvé (PID dans LOCK_FOUND_PID)
#   1 : propriétaire toujours inconnu/incomplet après attente
#   2 : le verrou a disparu pendant l'attente
#   3 : lien symbolique suspect détecté
_attendre_proprietaire_verrou() {
  local lock_path="$1"
  local tentative=0 pid=""

  LOCK_FOUND_PID=""
  while true; do
    if [[ ! -e "$lock_path" ]]; then
      return 2
    fi
    if [[ -L "$lock_path" || -L "$lock_path/owner" ]]; then
      return 3
    fi

    pid="$(_lire_pid_verrou "$lock_path" 2>/dev/null || true)"
    if [[ -n "$pid" ]]; then
      LOCK_FOUND_PID="$pid"
      return 0
    fi

    tentative=$((tentative + 1))
    if [[ "$tentative" -ge "$LOCK_OWNER_WAIT_ATTEMPTS" ]]; then
      return 1
    fi
    sleep "$LOCK_OWNER_WAIT_DELAY"
  done
}

_finaliser_acquisition_verrou() {
  local operation="$1"
  if ! _ecrire_info_verrou "$operation"; then
    rmdir "$LOCK_DIR" 2>/dev/null || true
    _liberer_verrou_reprise
    log_error "Impossible d'écrire les métadonnées du verrou : $LOCK_DIR/owner"
    exit "${EXIT_LOCK:-4}"
  fi
  LOCK_ACQUIRED=1
  installer_pieges_verrou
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

  (umask 077 && mkdir -p "$base_dir")
  LOCK_DIR="$base_dir/.mac-setup.lock"
  LOCK_RECOVERY_DIR="$base_dir/.mac-setup.lock.reprise"

  if mkdir -m 700 "$LOCK_DIR" 2>/dev/null; then
    _finaliser_acquisition_verrou "$operation"
    return 0
  fi

  # Un verrou existe déjà : vérifier s'il est valide, en initialisation ou abandonné.
  local etat_attente=0
  _attendre_proprietaire_verrou "$LOCK_DIR" || etat_attente=$?

  if [[ "$etat_attente" -eq 3 ]]; then
    log_error "Verrou invalide (lien symbolique détecté) : $LOCK_DIR"
    exit "${EXIT_LOCK:-4}"
  fi

  if [[ "$etat_attente" -eq 2 ]]; then
    # Le verrou vient d'être libéré pendant l'attente : tenter une acquisition propre.
    if mkdir -m 700 "$LOCK_DIR" 2>/dev/null; then
      _finaliser_acquisition_verrou "$operation"
      return 0
    fi
    log_error "Concurrence détectée lors de l'acquisition du verrou : $LOCK_DIR"
    exit "${EXIT_LOCK:-4}"
  fi

  if [[ "$etat_attente" -eq 1 ]]; then
    # Le fichier owner reste absent ou incomplet : ne jamais supprimer le verrou.
    log_error "Un verrou est présent mais son propriétaire reste inconnu (initialisation en cours ou incomplet) : $LOCK_DIR"
    log_info "Le verrou a été conservé par sécurité. Réessaie plus tard ou inspecte $LOCK_DIR."
    exit "${EXIT_LOCK:-4}"
  fi

  local pid_existant="$LOCK_FOUND_PID"
  local op_existante=""
  op_existante="$(_lire_operation_verrou "$LOCK_DIR" 2>/dev/null || true)"

  if _processus_actif "$pid_existant"; then
    log_error "Une autre opération Mac_setup est déjà en cours (PID $pid_existant, opération : $op_existante)."
    log_info "Attends la fin de l'opération en cours avant de relancer."
    exit "${EXIT_LOCK:-4}"
  fi

  # Reprise atomique d'un verrou abandonné (processus propriétaire inexistant).
  if [[ -L "$LOCK_RECOVERY_DIR" ]]; then
    log_error "Verrou de reprise invalide (lien symbolique détecté) : $LOCK_RECOVERY_DIR"
    exit "${EXIT_LOCK:-4}"
  fi

  if ! mkdir -m 700 "$LOCK_RECOVERY_DIR" 2>/dev/null; then
    log_error "Une autre opération tente déjà de reprendre le verrou abandonné : $LOCK_DIR"
    exit "${EXIT_LOCK:-4}"
  fi
  LOCK_RECOVERY_ACQUIRED=1
  installer_pieges_verrou

  # Revérifier que le verrou et son PID mort n'ont pas changé entre-temps.
  if [[ ! -d "$LOCK_DIR" || -L "$LOCK_DIR" || -L "$LOCK_DIR/owner" ]]; then
    _liberer_verrou_reprise
    log_error "L'état du verrou a changé pendant la reprise (concurrence détectée) : $LOCK_DIR"
    exit "${EXIT_LOCK:-4}"
  fi

  local pid_verif=""
  pid_verif="$(_lire_pid_verrou "$LOCK_DIR" 2>/dev/null || true)"
  if [[ "$pid_verif" != "$pid_existant" ]] || _processus_actif "$pid_verif"; then
    _liberer_verrou_reprise
    log_error "Le propriétaire du verrou a changé pendant la reprise (concurrence détectée)."
    exit "${EXIT_LOCK:-4}"
  fi

  log_warn "Verrou abandonné détecté (PID $pid_existant, opération : $op_existante). Nettoyage sécurisé..."
  if [[ -f "$LOCK_DIR/owner" && ! -L "$LOCK_DIR/owner" ]]; then
    unlink "$LOCK_DIR/owner" 2>/dev/null || true
  fi
  if [[ -f "$LOCK_DIR/owner.tmp.$pid_existant" && ! -L "$LOCK_DIR/owner.tmp.$pid_existant" ]]; then
    unlink "$LOCK_DIR/owner.tmp.$pid_existant" 2>/dev/null || true
  fi
  if ! rmdir "$LOCK_DIR" 2>/dev/null; then
    _liberer_verrou_reprise
    log_error "Impossible de nettoyer le verrou abandonné : $LOCK_DIR"
    log_info "Vérifie manuellement son contenu avant de réessayer."
    exit "${EXIT_LOCK:-4}"
  fi

  if mkdir -m 700 "$LOCK_DIR" 2>/dev/null; then
    _finaliser_acquisition_verrou "$operation"
    _liberer_verrou_reprise
    return 0
  fi

  _liberer_verrou_reprise
  log_error "Impossible d'acquérir le verrou après nettoyage (concurrence détectée)."
  exit "${EXIT_LOCK:-4}"
}

liberer_verrou() {
  nettoyer_temps
  _liberer_verrou_reprise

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
  if [[ -L "$lock_path" || -L "$lock_path/owner" ]]; then
    log_warn "Verrou suspect (lien symbolique) : $lock_path"
    return 1
  fi
  local pid_existant="" op_existante=""
  pid_existant="$(_lire_pid_verrou "$lock_path" 2>/dev/null || true)"
  op_existante="$(_lire_operation_verrou "$lock_path" 2>/dev/null || true)"
  if [[ -z "$pid_existant" ]]; then
    log_warn "Verrou présent sans propriétaire identifié (initialisation en cours ou incomplet) : $lock_path"
    return 1
  elif _processus_actif "$pid_existant"; then
    log_warn "Opération Mac_setup actuellement active (PID $pid_existant, opération : $op_existante)"
    return 1
  else
    log_warn "Verrou abandonné détecté (PID $pid_existant, opération : $op_existante) — sera nettoyé au prochain --apply"
    return 2
  fi
}
